import UIKit
import UserNotifications
import BackgroundTasks

/// Pembantu notifikasi lokal (padanan Notif.kt; iOS tidak punya "kanal").
enum Notif {
    static let idAbsen = "sidika.absen"
    static let idNilai = "sidika.nilai"
    static let idUjian = "sidika.ujian"

    static func minta() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func tampil(id: String, judul: String, isi: String) {
        let c = UNMutableNotificationContent()
        c.title = judul; c.body = isi; c.sound = .default
        let req = UNNotificationRequest(identifier: id, content: c,
                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    static func batal(_ id: String) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [id])
        c.removeDeliveredNotifications(withIdentifiers: [id])
    }
}

/// Klien kecil untuk api_notif.php (sama dengan ApiNotif.kt): daftar (POST, cookie), cek (GET, token), login (GET, cookie), keluar (POST, token).
enum ApiNotif {
    struct Hasil { let kode: Int; let json: [String: Any]? }

    /// Pengalihan (302 ke login) tidak diikuti: berarti sesi/token tidak berlaku.
    private final class TanpaRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let sesi: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 9
        return URLSession(configuration: c, delegate: TanpaRedirect(), delegateQueue: nil)
    }()

    static func panggil(_ aksi: String, cookie: String?, token: String?, post: Bool = false) async -> Hasil {
        guard let url = URL(string: Konfigurasi.urlApiNotif + "?aksi=" + aksi) else { return Hasil(kode: -1, json: nil) }
        var r = URLRequest(url: url)
        r.httpMethod = post ? "POST" : "GET"
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("SIDIKAApp/1.5", forHTTPHeaderField: "User-Agent")
        if let c = cookie, !c.isEmpty { r.setValue(c, forHTTPHeaderField: "Cookie") }
        if let t = token, !t.isEmpty { r.setValue(t, forHTTPHeaderField: "X-Sidika-Token") }
        if post { r.httpBody = Data() }
        do {
            let (data, resp) = try await sesi.data(for: r)
            let kode = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let j = (try? JSONSerialization.jsonObject(with: data.prefix(20_000))) as? [String: Any]
            return Hasil(kode: kode, json: j)
        } catch {
            return Hasil(kode: -1, json: nil)
        }
    }
}

/// Pengingat "guru belum absen" (padanan Pengingat.kt).
/// BEDA PENTING dengan Android: iOS tidak punya alarm tepat tiap 5 menit. Pemeriksaan berjalan lewat BGAppRefreshTask
/// (jadwalnya ditentukan iOS, biasanya 15 menit atau lebih, tidak dijamin) dan setiap aplikasi dibuka kembali.
/// Pengingat yang andal di iPhone membutuhkan push notification (APNs) dari server. Siswa tidak terpengaruh: absen hanya untuk guru/staf.
enum Pengingat {
    static let idTugas = "id.sch.smksyadika.ujian.pengingat"
    private static let interval: TimeInterval = 300
    private static let d = UserDefaults.standard
    private static let kToken = "notif_token", kPantau = "notif_pantau", kGagal = "notif_gagal", kCek = "notif_cek_terakhir", kPeran = "notif_peran"

    static var token: String? { d.string(forKey: kToken) }
    static var peran: String { d.string(forKey: kPeran) ?? "" }
    static var aktif: Bool { token != nil && d.bool(forKey: kPantau) && peran != "siswa" }

    /// Peran akun yang sedang login ("staf" | "siswa"), dikirim halaman web. Siswa: token/notifikasi absen sisa akun guru dibuang.
    static func setPeran(_ p: String) {
        guard p == "siswa" || p == "staf" else { return }
        d.set(p, forKey: kPeran)
        if p == "siswa" {
            if token != nil { hentikan(beritahuServer: true) } else { Notif.batal(Notif.idAbsen) }
        }
    }

    static func simpanToken(_ t: String, pantauAbsen: Bool) {
        d.set(t, forKey: kToken); d.set(pantauAbsen, forKey: kPantau); d.set(0, forKey: kGagal)
        d.set("staf", forKey: kPeran)   // server hanya memberi token kepada akun staf
        if pantauAbsen { jadwalkan(2) } else { batalJadwal() }
    }

    static func hentikan(beritahuServer: Bool) {
        let t = token
        for k in [kToken, kPantau, kGagal, kCek] { d.removeObject(forKey: k) }
        batalJadwal()
        Notif.batal(Notif.idAbsen)
        if beritahuServer, let t = t { Task { _ = await ApiNotif.panggil("keluar", cookie: nil, token: t, post: true) } }
    }

    // MARK: jadwal (BackgroundTasks)

    static func daftarTugas() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: idTugas, using: nil) { tugas in
            guard let t = tugas as? BGAppRefreshTask else { tugas.setTaskCompleted(success: false); return }
            let kerja = Task { await cek(); t.setTaskCompleted(success: true) }
            t.expirationHandler = { kerja.cancel() }
        }
    }

    static func jadwalkan(_ tundaDetik: TimeInterval) {
        let r = BGAppRefreshTaskRequest(identifier: idTugas)
        r.earliestBeginDate = Date(timeIntervalSinceNow: tundaDetik)
        try? BGTaskScheduler.shared.submit(r)   // gagal di Simulator; abaikan
    }

    static func batalJadwal() { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: idTugas) }

    /// Satu putaran pemeriksaan.
    static func cek() async {
        guard let t = token else { return }
        if peran == "siswa" { hentikan(beritahuServer: true); return }
        guard d.bool(forKey: kPantau) else { return }
        jadwalkan(interval)   // pengaman: rantai jadwal tidak putus walau jaringan mati
        let h = await ApiNotif.panggil("cek", cookie: nil, token: t)
        if h.kode == 401 || h.kode == 403 || (300...399).contains(h.kode) { hentikan(beritahuServer: false); return }
        guard let j = h.json, (j["ok"] as? Bool) == true else {
            let gagal = d.integer(forKey: kGagal) + 1
            d.set(gagal, forKey: kGagal)
            jadwalkan(min(interval * pow(2, Double(min(gagal - 1, 4))), 3600))
            return
        }
        d.set(0, forKey: kGagal)
        if (j["ingatkan"] as? Bool) == true {
            Notif.tampil(id: Notif.idAbsen, judul: "Anda belum absen",
                         isi: (j["pesan"] as? String) ?? "Segera lakukan absen hari ini di aplikasi SIDIKA.")
        } else {
            Notif.batal(Notif.idAbsen)
            let detik = (j["cek_lagi"] as? NSNumber)?.doubleValue ?? 1800
            jadwalkan(min(max(detik, 300), 43200))
        }
    }

    /// Dipanggil saat aplikasi kembali aktif (dibatasi 30 detik).
    static func cekCepat() {
        guard aktif else { return }
        let sekarang = Date().timeIntervalSince1970
        if sekarang - d.double(forKey: kCek) < 30 { return }
        d.set(sekarang, forKey: kCek)
        Task { await cek() }
    }
}
