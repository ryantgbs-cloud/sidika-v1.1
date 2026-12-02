import UIKit
import WebKit

/// Membuka SIDIKA dalam WKWebView dan menyediakan window.SidikaNative (lihat Jembatan.swift).
/// Padanan MainActivity.kt di Android; mode ujian ada di Ujian.swift (ModeUjian).
final class MainViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private(set) var web: WKWebView!
    private(set) var mode: ModeUjian!
    private let gps = GpsLokasi()

    private var dialogLingkungan = false
    private var dialogGagalTampil = false
    private var diAbsen = false                 // GPS hanya menyala saat halaman absen terbuka
    private var loginBaru = false               // true sejak form login disubmit sampai notifikasi login diproses
    private var awalDicek = false               // notifikasi awal login/aplikasi dibuka hanya sekali per proses
    private var tertunda: (u: String, p: String)?                 // username+password dari form login, menunggu hasil login
    private var cepatDipakai = false                              // true saat form diisi otomatis oleh biometrik
    private var akunTertunda: (u: String, p: String, ingat: Bool)?
    private var akunWaktu = Date.distantPast                      // akun hanya disimpan bila halaman berikutnya terbuka < 60 dtk

    private var alasanTutup: [String: String] = [:]
    private var penutup: UIView?
    private var penutupLabel: UILabel?

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    // MARK: - siklus

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white

        let cfg = WKWebViewConfiguration()
        cfg.applicationNameForUserAgent = Konfigurasi.userAgentTambahan
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Jembatan.skrip, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: Jembatan.skripJagaUjian, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc

        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = true
        web.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 16.4, *) { web.isInspectable = false }   // halaman ujian tidak bisa diperiksa lewat Safari Web Inspector
        view.addSubview(web)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: g.topAnchor), web.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: g.leadingAnchor), web.trailingAnchor.constraint(equalTo: g.trailingAnchor)
        ])

        mode = ModeUjian(vc: self)
        NotificationCenter.default.addObserver(self, selector: #selector(aktifLagi), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(masukLatar), name: UIApplication.didEnterBackgroundNotification, object: nil)
        Notif.minta()
        muatAwal()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        mode?.keluar()
        gps.lepas()
    }

    @objc private func aktifLagi() {
        Pemeriksa.segarkan()   // status jailbreak dibaca ulang setelah kembali dari Pengaturan
        if diAbsen { gps.mulai() }
        Pengingat.cekCepat()
    }

    @objc private func masukLatar() { gps.tundaBerhenti() }

    /// Cookie varian ikut terkirim di setiap permintaan (berjaga bila User-Agent tidak terbaca), lalu halaman awal dimuat.
    private func muatAwal() {
        let store = web.configuration.websiteDataStore.httpCookieStore
        let props: [HTTPCookiePropertyKey: Any] = [
            .domain: Konfigurasi.host, .path: "/", .name: "sidika_varian", .value: "ujian",
            .secure: "TRUE", .expires: Date().addingTimeInterval(31_536_000)
        ]
        if let c = HTTPCookie(properties: props) {
            store.setCookie(c) { [weak self] in self?.muat(Konfigurasi.awal) }
        } else {
            muat(Konfigurasi.awal)
        }
    }

    func muat(_ s: String) { if let u = URL(string: s) { web.load(URLRequest(url: u)) } }
    func kembaliKeDaftar() { muat(Konfigurasi.base + "cbt_siswa.php") }

    // MARK: - navigasi

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = navigationAction.request.url else { decisionHandler(.cancel); return }
        if navigationAction.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }   // iframe tidak dicegat (seperti Android)
        let skema = (u.scheme ?? "").lowercased()
        if ["about", "blob", "data", "javascript"].contains(skema) { decisionHandler(.allow); return }

        let dalam = (u.host ?? "").lowercased() == Konfigurasi.host
        let path = u.path.lowercased()
        if dalam && Ujian.halamanUjian(path) && !lingkunganAman(u.absoluteString) { decisionHandler(.cancel); return }   // jailbreak/simulator/debugger
        if mode.aktif && (!dalam || path.hasSuffix(".apk")) {
            toast("Selama ujian, tautan luar tidak dapat dibuka."); decisionHandler(.cancel); return
        }
        if path.hasSuffix(".apk") { toast("Berkas APK hanya untuk Android."); decisionHandler(.cancel); return }
        if dalam {
            aturGps(path)
            aturUjian(path)
            decisionHandler(.allow)
            return
        }
        UIApplication.shared.open(u)   // tautan luar dibuka di aplikasi/peramban lain, bukan di sini
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        let path = url.path.lowercased()
        let diLogin = path.contains("login")
        if url.host == Konfigurasi.host { aturGps(path); aturUjian(path) }

        if let t = tertunda {
            tertunda = nil
            if !diLogin { tawarkanAktif(t.u, t.p) }   // login berhasil -> tawarkan login cepat
        }
        var cepatGagal = false
        if cepatDipakai {
            cepatDipakai = false
            if diLogin {
                cepatGagal = true
                LoginCepat.hapus()
                toast("Login cepat gagal (password mungkin sudah diganti). Masuk dengan password lalu aktifkan login cepat lagi.")
            }
        }
        if let a = akunTertunda, !diLogin {   // login berhasil -> simpan atau hapus akun sesuai centang "Ingat akun saya"
            akunTertunda = nil
            if Date().timeIntervalSince(akunWaktu) < 60 { if a.ingat { Akun.simpan(a.u, a.p) } else { Akun.hapus() } }
        }
        if diLogin && !cepatGagal { pasangIngatAkun() }
        urusNotifikasi(url, diLogin)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { gagalMuat(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { gagalMuat(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    private func gagalMuat(_ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled { return }                       // dibatalkan oleh aplikasi (mis. ujian ditolak)
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return }    // pemuatan dihentikan oleh kebijakan navigasi
        if dialogGagalTampil || dialogLingkungan { return }
        dialogGagalTampil = true
        let ac = UIAlertController(title: "Tidak dapat memuat halaman", message: "Periksa koneksi internet Anda lalu coba lagi.", preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Coba lagi", style: .default) { [weak self] _ in
            guard let s = self else { return }
            s.dialogGagalTampil = false
            if s.web.url != nil { s.web.reload() } else { s.muat(Konfigurasi.awal) }
        })
        ac.addAction(UIAlertAction(title: "Tutup", style: .cancel) { [weak self] _ in self?.dialogGagalTampil = false })
        tampilkan(ac)
    }

    // MARK: - UI delegate (dialog JavaScript, jendela baru, kamera, jembatan)

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let ac = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        tampilkan(ac)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let ac = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        ac.addAction(UIAlertAction(title: "Batal", style: .cancel) { _ in completionHandler(false) })
        tampilkan(ac)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if prompt.hasPrefix(Jembatan.awalan) {
            // Panggilan jembatan SidikaNative: hanya dijawab untuk halaman utama dari host SIDIKA.
            guard frame.isMainFrame, frame.request.url?.host == Konfigurasi.host else { completionHandler(""); return }
            let nama = String(prompt.dropFirst(Jembatan.awalan.count))
            let args = (try? JSONSerialization.jsonObject(with: Data((defaultText ?? "[]").utf8))) as? [Any] ?? []
            completionHandler(tangani(nama, args))
            return
        }
        let ac = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        ac.addTextField { $0.text = defaultText }
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(ac.textFields?.first?.text) })
        ac.addAction(UIAlertAction(title: "Batal", style: .cancel) { _ in completionHandler(nil) })
        tampilkan(ac)
    }

    /// target=_blank / window.open: tidak membuka jendela baru; halaman SIDIKA dimuat di sini, tautan luar dibuka di luar.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let u = navigationAction.request.url {
            if u.host == Konfigurasi.host { webView.load(navigationAction.request) }
            else if mode.aktif { toast("Selama ujian, tautan luar tidak dapat dibuka.") }
            else { UIApplication.shared.open(u) }
        }
        return nil
    }

    /// Kamera hanya untuk halaman SIDIKA (padanan onPermissionRequest).
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host == Konfigurasi.host ? .grant : .deny)
    }

    // MARK: - jembatan SidikaNative

    /// Menangani satu panggilan SidikaNative.<nama>(...). Selalu di utas utama. Mengembalikan teks untuk JS ("" bila tidak ada nilai).
    private func tangani(_ nama: String, _ a: [Any]) -> String {
        func s(_ i: Int) -> String {
            guard i < a.count else { return "" }
            if let x = a[i] as? String { return x }
            return String(describing: a[i])
        }
        func kosong(_ x: String) -> Bool { x.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        switch nama {
        case "status":
            if diAbsen { Pemeriksa.segarkan() }   // di halaman absen pemeriksaan selalu dibaca segar
            return Pemeriksa.status()
        case "lokasi":
            if !gps.berjalan { gps.mulai() }
            return gps.json(nonce: String(s(0).prefix(64)))
        case "gpsStatus":
            if !gps.berjalan { gps.mulai() }
            return gps.statusJson()
        case "absenSelesai":
            Notif.batal(Notif.idAbsen); Pengingat.cekCepat()
        case "peran":
            Pengingat.setPeran(String(s(0).prefix(12)))
        case "ujianAturan":
            if let d = s(0).data(using: .utf8), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                mode.pinWajib = ((j["pin"] as? NSNumber)?.intValue ?? 0) == 1
                mode.grace = min(max((j["grace"] as? NSNumber)?.intValue ?? 10, 0), 120)
            }
        case "ujianBukti":
            return mode.bukti(nonce: s(0))
        case "ujianInfo":
            return jsonString(["v": 2, "aktif": mode.aktif, "pin": mode.tersemat] as [String: Any])
        case "muatUlangGps":
            gps.muatUlang()
        case "bukaPengaturan":
            if let u = URL(string: UIApplication.openSettingsURLString) { DispatchQueue.main.async { UIApplication.shared.open(u) } }
        case "cepatTersedia":
            return (LoginCepat.bisaBiometrik && LoginCepat.terdaftar) ? "1" : "0"
        case "masukCepat":
            DispatchQueue.main.async { [weak self] in self?.masukDenganBiometrik() }
        case "akunSubmit":
            loginBaru = true
            if kosong(s(0)) || s(1).isEmpty { return "" }
            akunTertunda = (s(0), s(1), (a.count > 2 ? a[2] as? Bool : nil) ?? false)
            akunWaktu = Date()
        case "tawarkanSimpan":
            if cepatDipakai || kosong(s(0)) || s(1).isEmpty || !LoginCepat.bisaBiometrik { return "" }
            if LoginCepat.username() == s(0) && LoginCepat.terdaftar { return "" }   // sudah aktif untuk akun ini
            tertunda = (s(0), s(1))
        default:
            break
        }
        return ""
    }

    // MARK: - GPS & mode ujian sesuai halaman

    /// GPS menyala hanya di halaman absen; keluar dari absen -> ditahan 3 menit lalu dimatikan.
    private func aturGps(_ path: String) {
        let absen = path.lowercased().contains("absen")
        if absen { diAbsen = true; gps.mulai() } else if diAbsen { diAbsen = false; gps.tundaBerhenti() }
    }

    /// Mode ujian menyala selama halaman cbt_kerjakan terbuka dan padam begitu ditinggalkan.
    private func aturUjian(_ path: String) {
        if Ujian.halamanUjian(path) { mode.masuk() } else if mode.aktif { mode.keluar() }
    }

    /// false = ujian tidak boleh dibuka (simulator, jailbreak, debugger); dialog tampil sampai diperbaiki atau siswa kembali.
    private func lingkunganAman(_ url: String) -> Bool {
        guard let m = Ujian.lingkunganBermasalah() else { return true }
        tampilLingkungan(m, url)
        return false
    }

    private func tampilLingkungan(_ pesan: String, _ url: String) {
        if dialogLingkungan { return }
        dialogLingkungan = true; mode.dialogSendiri(true)
        let ac = UIAlertController(title: "Ujian belum bisa dibuka", message: pesan, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Sudah saya perbaiki", style: .default) { [weak self] _ in
            guard let s = self else { return }
            s.dialogLingkungan = false; s.mode.dialogSendiri(false)
            if let lagi = Ujian.lingkunganBermasalah() { s.tampilLingkungan(lagi, url) } else { s.muat(url) }
        })
        ac.addAction(UIAlertAction(title: "Kembali", style: .cancel) { [weak self] _ in
            guard let s = self else { return }
            s.dialogLingkungan = false; s.mode.dialogSendiri(false)
            if !s.web.canGoBack { s.kembaliKeDaftar() }
        })
        tampilkan(ac)
    }

    // MARK: - notifikasi dari server

    private func ambilCookie(_ selesai: @escaping (String) -> Void) {
        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let teks = cookies.filter { c in
                let d = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return Konfigurasi.host == d || Konfigurasi.host.hasSuffix("." + d)
            }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            selesai(teks)
        }
    }

    /// Dipanggil tiap halaman selesai dimuat.
    private func urusNotifikasi(_ url: URL, _ diLogin: Bool) {
        guard Konfigurasi.notifServer, url.absoluteString.hasPrefix(Konfigurasi.base) else { return }
        let path = url.path.lowercased()
        if path.contains("logout") {
            Pengingat.hentikan(beritahuServer: true); loginBaru = false; awalDicek = false; return
        }
        if diLogin || !(loginBaru || !awalDicek) { return }
        let daftar = loginBaru || Pengingat.token == nil   // token baru hanya dibuat saat login, bukan tiap aplikasi dibuka
        loginBaru = false; awalDicek = true
        ambilCookie { [weak self] cookie in
            Task {
                if daftar {
                    let h = await ApiNotif.panggil("daftar", cookie: cookie, token: nil, post: true)
                    if let j = h.json, (j["ok"] as? Bool) == true {
                        if let t = j["token"] as? String, !t.isEmpty {
                            Pengingat.simpanToken(t, pantauAbsen: (j["pantau_absen"] as? Bool) ?? false)
                        } else {
                            Pengingat.hentikan(beritahuServer: true)   // akun siswa: buang token/jadwal sisa akun guru di iPhone ini
                        }
                    }
                }
                let l = await ApiNotif.panggil("login", cookie: cookie, token: nil)
                guard let j = l.json, (j["ok"] as? Bool) == true, let arr = j["perbaikan"] as? [[String: Any]], !arr.isEmpty else { return }
                var baris: [String] = []
                for o in arr {
                    let judul = (o["judul"] as? String) ?? ""
                    let isi = (o["isi"] as? String) ?? ""
                    if judul.isEmpty && isi.isEmpty { continue }
                    baris.append(!judul.isEmpty && !isi.isEmpty ? "\(judul)\n\(isi)" : judul + isi)
                }
                if !baris.isEmpty { await MainActor.run { self?.tampilPerbaikan(baris) } }
            }
        }
    }

    /// Pemberitahuan perbaikan nilai saat awal login: dialog di layar + notifikasi.
    private func tampilPerbaikan(_ baris: [String]) {
        let tampil = Array(baris.prefix(5))
        let pesan = tampil.joined(separator: "\n\n") + (baris.count > 5 ? "\n\ndan \(baris.count - 5) lainnya" : "")
        Notif.tampil(id: Notif.idNilai, judul: "Pemberitahuan (\(baris.count))", isi: pesan)
        let ac = UIAlertController(title: "Pemberitahuan", message: pesan, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default))
        tampilkan(ac)
    }

    // MARK: - ingat akun & login cepat

    /// Di halaman login: sisipkan kotak centang "Ingat akun saya", isi username+password tersimpan, dan laporkan saat form disubmit.
    private func pasangIngatAkun() {
        let a = Akun.baca()
        let js = #"(function(u,p,ada){var f=document.getElementById('lf');if(!f||f.getAttribute('data-ingat'))return;f.setAttribute('data-ingat','1');"#
            + #"var nx=f.querySelector('[name=next]');if(nx&&!nx.value)nx.value='absen.php';"#
            + #"var btn=document.getElementById('btn')||f.querySelector('button[type=submit]');"#
            + #"var w=document.createElement('label');w.style.cssText='display:flex;align-items:center;gap:9px;margin:16px 0 0;font-size:13px;font-weight:500;color:#222;cursor:pointer';"#
            + #"var c=document.createElement('input');c.type='checkbox';c.id='ingat-akun';c.checked=true;c.style.cssText='width:18px;height:18px;margin:0;padding:0;accent-color:#ef4b55;flex:none';"#
            + #"w.appendChild(c);w.appendChild(document.createTextNode('Ingat akun saya'));"#
            + #"if(btn&&btn.parentNode===f)f.insertBefore(w,btn);else f.appendChild(w);"#
            + #"if(ada){var un=f.querySelector('[name=username]'),pw=f.querySelector('[name=password]');if(un)un.value=u;if(pw)pw.value=p;}"#
            + #"f.addEventListener('submit',function(){try{window.SidikaNative.akunSubmit(f.querySelector('[name=username]').value,f.querySelector('[name=password]').value,c.checked);}catch(e){}});"#
            + #"})("# + jsQuote(a?.0 ?? "") + "," + jsQuote(a?.1 ?? "") + "," + (a != nil ? "true" : "false") + ")"
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    private func tawarkanAktif(_ u: String, _ p: String) {
        let ac = UIAlertController(title: "Aktifkan login cepat?",
                                   message: "Login berikutnya cukup dengan Face ID/Touch ID. Password Anda disimpan terenkripsi di iPhone ini dan hanya bisa dibuka dengan biometrik Anda.",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Aktifkan", style: .default) { [weak self] _ in
            LoginCepat.aktifkan(u: u, p: p) { ok in
                self?.toast(ok ? "Login cepat aktif. Berikutnya masuk dengan Face ID/Touch ID." : "Login cepat tidak dapat diaktifkan di iPhone ini.")
            }
        })
        ac.addAction(UIAlertAction(title: "Nanti", style: .cancel))
        tampilkan(ac)
    }

    private func masukDenganBiometrik() {
        guard LoginCepat.terdaftar else { return }
        LoginCepat.baca { [weak self] hasil in
            guard let s = self else { return }
            switch hasil {
            case .berhasil(let u, let p): s.isiFormLogin(u, p)
            case .dibatalkan: break
            case .hilang:   // termasuk biometrik baru ditambahkan di iPhone (kunci otomatis tidak berlaku)
                LoginCepat.hapus()
                s.toast("Login cepat perlu diaktifkan ulang. Masuk dengan password lalu aktifkan lagi.")
                s.web.reload()
            }
        }
    }

    private func isiFormLogin(_ u: String, _ p: String) {
        cepatDipakai = true
        let js = #"(function(u,p){var f=document.getElementById('lf');if(!f)return;f.querySelector('[name=username]').value=u;f.querySelector('[name=password]').value=p;if(f.requestSubmit){f.requestSubmit();}else{f.submit();}})("#
            + jsQuote(u) + "," + jsQuote(p) + ")"
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - penutup layar & toast & dialog

    /// Penutup hitam di atas isi ujian: "snapshot" = saat app kehilangan fokus (thumbnail app switcher), "layar" = layar sedang direkam/dicerminkan.
    func aturPenutup(_ alasan: String, _ pesan: String, _ tampil: Bool) {
        if tampil { alasanTutup[alasan] = pesan } else { alasanTutup.removeValue(forKey: alasan) }
        if alasanTutup.isEmpty {
            penutup?.removeFromSuperview(); penutup = nil; penutupLabel = nil
            return
        }
        if penutup == nil {
            let v = UIView()
            v.backgroundColor = .black
            v.translatesAutoresizingMaskIntoConstraints = false
            let l = UILabel()
            l.textColor = .white; l.numberOfLines = 0; l.textAlignment = .center
            l.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
            l.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(l)
            view.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                l.centerXAnchor.constraint(equalTo: v.centerXAnchor), l.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                l.leadingAnchor.constraint(greaterThanOrEqualTo: v.leadingAnchor, constant: 24),
                l.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -24)
            ])
            penutup = v; penutupLabel = l
        }
        penutupLabel?.text = alasanTutup["layar"] ?? alasanTutup["snapshot"] ?? ""
        if let v = penutup { view.bringSubviewToFront(v) }
        view.layoutIfNeeded()   // harus selesai sebelum iOS mengambil gambar app switcher
    }

    func toast(_ teks: String) {
        DispatchQueue.main.async { [weak self] in
            guard let s = self else { return }
            let kotak = UIView()
            kotak.backgroundColor = UIColor(white: 0.1, alpha: 0.9)
            kotak.layer.cornerRadius = 12
            kotak.translatesAutoresizingMaskIntoConstraints = false
            let l = UILabel()
            l.text = teks; l.numberOfLines = 0; l.textColor = .white; l.textAlignment = .center
            l.font = UIFont.systemFont(ofSize: 14)
            l.translatesAutoresizingMaskIntoConstraints = false
            kotak.addSubview(l)
            s.view.addSubview(kotak)
            NSLayoutConstraint.activate([
                l.topAnchor.constraint(equalTo: kotak.topAnchor, constant: 10), l.bottomAnchor.constraint(equalTo: kotak.bottomAnchor, constant: -10),
                l.leadingAnchor.constraint(equalTo: kotak.leadingAnchor, constant: 16), l.trailingAnchor.constraint(equalTo: kotak.trailingAnchor, constant: -16),
                kotak.centerXAnchor.constraint(equalTo: s.view.centerXAnchor),
                kotak.bottomAnchor.constraint(equalTo: s.view.safeAreaLayoutGuide.bottomAnchor, constant: -40),
                kotak.leadingAnchor.constraint(greaterThanOrEqualTo: s.view.leadingAnchor, constant: 24),
                kotak.trailingAnchor.constraint(lessThanOrEqualTo: s.view.trailingAnchor, constant: -24)
            ])
            UIView.animate(withDuration: 0.3, delay: 3.0, options: [], animations: { kotak.alpha = 0 }) { _ in kotak.removeFromSuperview() }
        }
    }

    /// Menampilkan dialog di atas tampilan teratas; bila sudah ada dialog lain, menunggu sampai tertutup.
    private func tampilkan(_ ac: UIAlertController) {
        var t: UIViewController = self
        while let p = t.presentedViewController, !(p is UIAlertController) { t = p }
        if t.presentedViewController != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.tampilkan(ac) }
            return
        }
        t.present(ac, animated: true)
    }
}
