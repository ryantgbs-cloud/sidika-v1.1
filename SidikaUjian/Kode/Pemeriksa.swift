import UIKit
import Darwin

/// Pemeriksaan perangkat (padanan Pemeriksa di Android): simulator, jailbreak, debugger.
/// Dilaporkan ke halaman web lewat SidikaNative.status() dengan bentuk JSON yang sama.
enum Pemeriksa {
    static var simulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    private static let jalurJB = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app", "/Applications/Installer.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib", "/usr/lib/libhooker.dylib", "/usr/lib/substitute-loader.dylib",
        "/bin/bash", "/usr/sbin/sshd", "/usr/bin/sshd", "/etc/apt", "/private/var/lib/apt/", "/var/jb", "/private/preboot/jb"
    ]

    private static var cacheWaktu = Date.distantPast
    private static var cacheJB = ""

    /// Buang cache 20 detik (dipanggil saat aplikasi kembali aktif).
    static func segarkan() { cacheWaktu = .distantPast }

    /// Hasil jailbreak() disimpan 20 detik agar pemantauan tiap detik tetap ringan. Panggil hanya dari utas utama.
    static func jailbreakCache() -> String {
        if Date().timeIntervalSince(cacheWaktu) > 20 { cacheJB = jailbreak(); cacheWaktu = Date() }
        return cacheJB
    }

    /// "" = tidak terdeteksi; selain itu petunjuk singkat (jalur/cara deteksi).
    static func jailbreak() -> String {
        if simulator { return "" }
        for p in jalurJB where FileManager.default.fileExists(atPath: p) { return p }
        let uji = "/private/sidika_uji.txt"   // aplikasi biasa tidak boleh menulis di luar sandbox
        if (try? "x".write(toFile: uji, atomically: true, encoding: .utf8)) != nil {
            try? FileManager.default.removeItem(atPath: uji)
            return "tulis-sistem"
        }
        if let u = URL(string: "cydia://package/com.example.package"), UIApplication.shared.canOpenURL(u) { return "cydia" }
        return ""
    }

    static func debuggerTerpasang() -> Bool {
        var info = kinfo_proc()
        var ukuran = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let r = sysctl(&mib, UInt32(mib.count), &info, &ukuran, nil, 0)
        return r == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }

    /// v:3 = klien yang punya lokasi() dan ujian*. Kunci sama dengan Android; apps/mockop selalu kosong di iOS.
    static func status() -> String {
        let jb = jailbreakCache()
        let o: [String: Any] = [
            "v": 3, "app": Konfigurasi.versi, "dev": false, "adb": debuggerTerpasang(),
            "root": !jb.isEmpty, "rootm": jb, "emu": simulator,
            "apps": [String](), "mockop": [String]()
        ]
        return jsonString(o)
    }
}
