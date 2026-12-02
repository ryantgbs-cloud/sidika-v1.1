import UIKit
import WebKit
#if canImport(AutomaticAssessmentConfiguration)
import AutomaticAssessmentConfiguration
#endif

enum Ujian {
    static let halaman = "cbt_kerjakan"

    static func halamanUjian(_ path: String?) -> Bool { (path ?? "").lowercased().contains(halaman) }

    /// Pemeriksaan lengkap saat halaman ujian hendak dibuka. nil = aman; selain itu kalimat untuk siswa.
    static func lingkunganBermasalah() -> String? {
        Pemeriksa.segarkan()
        return lingkunganCepat()
    }

    /// Pemeriksaan ringan untuk pemantauan tiap detik selama ujian (jailbreak di-cache 20 detik).
    static func lingkunganCepat() -> String? {
        if Konfigurasi.tolakSimulator && Pemeriksa.simulator { return "Ujian tidak dapat dikerjakan di simulator." }
        if Konfigurasi.tolakJailbreak && !Pemeriksa.jailbreakCache().isEmpty {
            return "iPhone ini terdeteksi jailbreak. Ujian hanya dapat dikerjakan di iPhone tanpa jailbreak."
        }
        if Konfigurasi.tolakDebugger && Pemeriksa.debuggerTerpasang() {
            return "Aplikasi sedang terhubung ke debugger. Lepaskan sambungan lalu coba lagi."
        }
        return nil
    }
}

/// Mengelola siklus mode ujian: pemantauan berkala, pelaporan ke halaman ujian, pengaman tampilan, dan kunci layar.
/// Aturan blokir, hitungan, dan riwayat tetap satu: di server (cbt_langgar) lewat window.SidikaUjian.
final class ModeUjian: NSObject {
    private weak var vc: MainViewController?

    private(set) var aktif = false
    /// Diisi halaman ujian lewat SidikaNative.ujianAturan: true = layar wajib terkunci (Akses Terpandu/AAC).
    var pinWajib = false
    /// Lama peringatan (detik) dari pengaturan cbt_peringatan_detik; dipakai pada teks notifikasi.
    var grace = 10
    var dialogTampil = false

    private var terakhir: [String: Date] = [:]
    private var antre: [String] = []
    private var sejak: [String: Date] = [:]
    private var mengirim = false
    private var gagalKirim = 0
    private var pernahPin = false
    private var pinTerlepas = false
    private var dijeda = false
    private var layarDikunci = false
    private var putaran = 0
    private var membersihkan = false
    private var layarLuar = false
    private var terakhirDialogSemat = Date.distantPast
    private var timer: Timer?
    private var fokusTimer: Timer?
    private var pengamat: [NSObjectProtocol] = []
    private var aacBerjalan = false

    #if canImport(AutomaticAssessmentConfiguration)
    private var sesiAAC: AEAssessmentSession?
    #endif

    init(vc: MainViewController) {
        self.vc = vc
        super.init()
    }

    /// Terkunci = Akses Terpandu menyala atau sesi Automatic Assessment berjalan.
    var tersemat: Bool { aacBerjalan || UIAccessibility.isGuidedAccessEnabled }

    // MARK: - siklus

    func masuk() {
        if aktif { return }
        aktif = true; putaran = 0; pernahPin = false; pinTerlepas = false
        sejak.removeAll(); antre.removeAll(); mengirim = false; gagalKirim = 0
        dijeda = false; layarDikunci = false
        // Layar dijaga menyala selama ujian (padanan FLAG_KEEP_SCREEN_ON).
        UIApplication.shared.isIdleTimerDisabled = true
        vc?.web.allowsBackForwardNavigationGestures = false
        if Konfigurasi.sembunyikanAksesibilitas { vc?.web.accessibilityElementsHidden = true }
        bersihkanKlip()
        daftarPengamat()
        sematkan()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.periksa() }
    }

    func keluar() {
        if !aktif { return }
        aktif = false; pinWajib = false
        timer?.invalidate(); timer = nil
        fokusTimer?.invalidate(); fokusTimer = nil
        for p in pengamat { NotificationCenter.default.removeObserver(p) }
        pengamat.removeAll()
        UIApplication.shared.isIdleTimerDisabled = false
        vc?.web.allowsBackForwardNavigationGestures = true
        vc?.web.accessibilityElementsHidden = false
        vc?.aturPenutup("snapshot", "", false)
        vc?.aturPenutup("layar", "", false)
        lepasSemat()
        Notif.batal(Notif.idUjian)
        sejak.removeAll(); antre.removeAll(); mengirim = false
    }

    func dialogSendiri(_ tampil: Bool) { dialogTampil = tampil }

    // MARK: - penyematan layar

    #if canImport(AutomaticAssessmentConfiguration)
    private func sematkan() {
        guard Konfigurasi.pakaiAAC else { return }
        if sesiAAC == nil {
            let s = AEAssessmentSession(configuration: AEAssessmentConfiguration())
            s.delegate = self
            sesiAAC = s
        }
        if let s = sesiAAC, !s.isActive { s.begin() }
    }
    private func lepasSemat() {
        if let s = sesiAAC, s.isActive { s.end() }
        sesiAAC = nil
        aacBerjalan = false
    }
    #else
    private func sematkan() {}
    private func lepasSemat() { aacBerjalan = false }
    #endif

    // MARK: - pengamat sistem

    private func daftarPengamat() {
        let n = NotificationCenter.default
        func p(_ nama: Notification.Name, _ aksi: @escaping () -> Void) {
            pengamat.append(n.addObserver(forName: nama, object: nil, queue: .main) { _ in aksi() })
        }
        p(UIApplication.willResignActiveNotification) { [weak self] in self?.akanNonaktif() }
        p(UIApplication.didBecomeActiveNotification) { [weak self] in self?.aktifLagi() }
        p(UIApplication.didEnterBackgroundNotification) { [weak self] in self?.masukLatar() }
        p(UIApplication.protectedDataWillBecomeUnavailableNotification) { [weak self] in self?.layarDikunci = true }
        p(UIApplication.userDidTakeScreenshotNotification) { [weak self] in self?.lapor("screenshot", "tangkapan layar") }
        p(UIScreen.capturedDidChangeNotification) { [weak self] in self?.periksaLayarLuar() }
        p(UIPasteboard.changedNotification) { [weak self] in if self?.membersihkan == false { self?.bersihkanKlip() } }
        p(UIAccessibility.guidedAccessStatusDidChangeNotification) { [weak self] in self?.periksa() }
    }

    /// Aplikasi kehilangan fokus (panel notifikasi/Pusat Kontrol, panggilan masuk, app switcher).
    private func akanNonaktif() {
        guard aktif else { return }
        // Tutup isi ujian agar thumbnail app switcher tidak memuat soal (padanan FLAG_SECURE pada Recent apps).
        vc?.aturPenutup("snapshot", "SIDIKA Ujian", true)
        fokusTimer?.invalidate()
        fokusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            guard let s = self, s.aktif, !s.dijeda, !s.dialogTampil, UIApplication.shared.applicationState != .active else { return }
            s.kondisi("fokus", true)   // jeda 1 detik agar kilatan sistem tidak dihitung
        }
    }

    private func aktifLagi() {
        dijeda = false; layarDikunci = false
        fokusTimer?.invalidate()
        guard aktif else { return }
        vc?.aturPenutup("snapshot", "", false)
        kondisi("fokus", false)
        kondisi("tab", false)
        Notif.batal(Notif.idUjian)
    }

    /// Aplikasi ditinggalkan (Home, aplikasi lain). Layar dikunci tombol samping BUKAN pelanggaran (bila iPhone memakai kode sandi).
    private func masukLatar() {
        dijeda = true
        fokusTimer?.invalidate()
        guard aktif else { return }
        var tugas = UIBackgroundTaskIdentifier.invalid
        tugas = UIApplication.shared.beginBackgroundTask(withName: "sidika-ujian") {
            UIApplication.shared.endBackgroundTask(tugas)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            if let s = self, s.aktif, s.dijeda, !s.layarDikunci {
                s.kondisi("tab", true)
                Notif.tampil(id: Notif.idUjian, judul: "Kembali ke ujian sekarang!",
                             isi: "Anda meninggalkan layar ujian. Kembali dalam \(s.grace) detik atau ujian Anda diblokir.")
            }
            if tugas != .invalid { UIApplication.shared.endBackgroundTask(tugas) }
        }
    }

    // MARK: - kondisi (status menyala/padam -> halaman ujian)

    private func kondisi(_ nama: String, _ menyala: Bool) {
        guard aktif else { return }
        let n = Date()
        if menyala {
            if sejak[nama] != nil { return }
            sejak[nama] = n
            dorong("window.SidikaUjian.kondisi(\(jsQuote(nama)),true,0)")
        } else {
            guard let t = sejak.removeValue(forKey: nama) else { return }
            // lama aktif ikut dikirim: halaman tetap bisa memutuskan walau JS sempat dibekukan saat di latar
            dorong("window.SidikaUjian.kondisi(\(jsQuote(nama)),false,\(Int(n.timeIntervalSince(t))))")
        }
    }

    /// iPad: Split View / Slide Over / jendela diperkecil. iPhone tidak mengalaminya.
    private func jendelaSempit() -> Bool {
        guard let v = vc?.view, let w = v.window else { return false }
        if w.bounds.width < w.screen.bounds.width * 0.9 { return true }
        if UIDevice.current.userInterfaceIdiom == .pad && v.traitCollection.horizontalSizeClass == .compact { return true }
        return false
    }

    private func periksaLayarLuar() {
        let dir = vc?.view.window?.screen.isCaptured ?? UIScreen.main.isCaptured
        layarLuar = dir
        vc?.aturPenutup("layar", "Perekaman atau pencerminan layar terdeteksi.\nHentikan untuk melanjutkan ujian.", dir)
        kondisi("layar", dir)
    }

    // MARK: - pemantauan berkala (1 detik)

    private func periksa() {
        guard aktif else { return }
        putaran += 1
        kondisi("split", jendelaSempit())

        let semat = tersemat
        if semat { pernahPin = true; pinTerlepas = false } else if pernahPin { pernahPin = false; pinTerlepas = true }
        if pinWajib && pinTerlepas { kondisi("pin", true); if putaran % 5 == 0 { sematkan() } } else { kondisi("pin", false) }
        if !semat && pinWajib && !pinTerlepas && !dialogTampil && putaran >= 3 { tampilDialogSemat() }

        if putaran % 3 == 0 { periksaLayarLuar() }
        kondisi("lingkungan", Ujian.lingkunganCepat() != nil)
    }

    private func tampilDialogSemat() {
        guard let vc = vc, vc.presentedViewController == nil else { return }
        if Date().timeIntervalSince(terakhirDialogSemat) < 20 { return }
        terakhirDialogSemat = Date()
        dialogTampil = true
        let aac = Konfigurasi.pakaiAAC
        let pesan = aac
            ? "Ujian ini mewajibkan layar dikunci agar aplikasi lain tidak bisa dibuka. Tekan Kunci layar."
            : "Ujian ini mewajibkan Akses Terpandu agar aplikasi lain tidak bisa dibuka.\n\n1. Pengaturan > Aksesibilitas > Akses Terpandu > nyalakan.\n2. Kembali ke layar ujian lalu klik tiga kali tombol samping (atau tombol Home).\n3. Tekan Mulai."
        let ac = UIAlertController(title: "Mode ujian", message: pesan, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: aac ? "Kunci layar" : "Sudah saya aktifkan", style: .default) { [weak self] _ in
            self?.dialogTampil = false
            if aac { self?.sematkan() }
        })
        ac.addAction(UIAlertAction(title: "Kembali ke daftar ujian", style: .cancel) { [weak self] _ in
            self?.dialogTampil = false
            self?.vc?.kembaliKeDaftar()
        })
        vc.present(ac, animated: true)
    }

    // MARK: - klip

    private func bersihkanKlip() {
        if membersihkan { return }
        membersihkan = true
        UIPasteboard.general.items = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.membersihkan = false }
    }

    // MARK: - bukti perangkat untuk server

    /// JSON {app, pin, secure, sig}. sig = HMAC-SHA256("nonce|app|pin|secure") dengan kunci HMAC; kosong bila kunci belum diisi.
    /// secure selalu 0 di iPhone: iOS tidak bisa memblokir screenshot (tidak ada FLAG_SECURE); screenshot hanya dideteksi dan dilaporkan.
    func bukti(nonce: String) -> String {
        let app = Konfigurasi.versi
        let pin = tersemat ? 1 : 0
        let secure = 0
        let p = "\(String(nonce.prefix(64)))|\(app)|\(pin)|\(secure)"
        let sig = Konfigurasi.hmac.isEmpty ? "" : hmacHex(p, kunci: Konfigurasi.hmac)
        return jsonString(["app": app, "pin": pin, "secure": secure, "sig": sig] as [String: Any])
    }

    // MARK: - pelaporan ke halaman ujian

    /// Tindakan sesaat (tempel/salin/screenshot). Tempel/salin selalu diteruskan; jenis lain dibatasi sekali tiap 8 detik.
    func lapor(_ jenis: String, _ detail: String = "") {
        guard aktif else { return }
        let n = Date()
        let jeda: TimeInterval = (jenis == "tempel" || jenis == "tempel_diduga" || jenis == "salin") ? 0 : 8
        if let t = terakhir[jenis], n.timeIntervalSince(t) < jeda { return }
        terakhir[jenis] = n
        dorong("window.SidikaUjian.lapor(\(jsQuote(jenis)),\(jsQuote(detail)))")
    }

    private func dorong(_ ekspresi: String) {
        antre.append(ekspresi)
        if antre.count > 60 { antre.removeFirst() }
        kirim()
    }

    private func kirim() {
        if mengirim || antre.isEmpty { return }
        let e = antre[0]
        mengirim = true
        let js = "(function(){try{if(window.SidikaUjian){" + e + ";return 1}}catch(x){}return 0})()"
        vc?.web.evaluateJavaScript(js) { [weak self] hasil, _ in
            guard let s = self else { return }
            s.mengirim = false
            if (hasil as? NSNumber)?.intValue == 1 {
                if !s.antre.isEmpty { s.antre.removeFirst() }
                s.gagalKirim = 0
                s.kirim()
            } else {
                s.gagalKirim += 1
                if s.gagalKirim < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { s.kirim() }   // halaman belum siap: coba lagi
                } else {
                    s.antre.removeAll(); s.gagalKirim = 0
                }
            }
        }
    }
}

#if canImport(AutomaticAssessmentConfiguration)
extension ModeUjian: AEAssessmentSessionDelegate {
    func assessmentSessionDidBegin(_ session: AEAssessmentSession) { aacBerjalan = true }
    func assessmentSession(_ session: AEAssessmentSession, failedToBeginWithError error: Error) { aacBerjalan = false; sesiAAC = nil }
    func assessmentSession(_ session: AEAssessmentSession, wasInterruptedWithError error: Error) { aacBerjalan = false }
    func assessmentSessionDidEnd(_ session: AEAssessmentSession) { aacBerjalan = false }
}
#endif
