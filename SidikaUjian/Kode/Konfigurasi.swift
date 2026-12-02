import Foundation
import CryptoKit

/// Pengaturan tetap aplikasi (padanan konstanta Kunci/Ujian di versi Android).
enum Konfigurasi {
    static let base = "https://ujian.smksyadikasumedang.sch.id/"
    static let host = "ujian.smksyadikasumedang.sch.id"
    static let awal = base + "login.php?next=absen.php"
    static let urlApiNotif = base + "api_notif.php"

    /// Ditambahkan ke User-Agent. Sama seperti Android + SIDIKA-IOS/1 agar server bisa membedakan klien iPhone.
    static let userAgentTambahan = "SIDIKAApp/1.1 SIDIKA-App/3 SIDIKA-UJIAN/2 SIDIKA-VARIAN/ujian SIDIKA-IOS/1"

    /// false = matikan pengingat/notifikasi dari api_notif.php.
    static let notifServer = true
    /// true = ujian tidak dibuka di Simulator / iPhone jailbreak / saat debugger terpasang.
    static let tolakSimulator = true
    static let tolakJailbreak = true
    /// Set false HANYA saat Anda menjalankan dari Xcode di iPhone (Xcode memasang debugger).
    static let tolakDebugger = true
    /// true = isi ujian disembunyikan dari VoiceOver (padanan SEMBUNYIKAN_AKSESIBILITAS di Android).
    static let sembunyikanAksesibilitas = true
    /// true = coba memulai Automatic Assessment Configuration (kunci layar penuh). Butuh entitlement dari Apple, lihat README_IOS.txt.
    static let pakaiAAC = false

    /// Kunci HMAC dari Config/Rahasia.lokal.xcconfig (SIDIKA_HMAC) lewat Info.plist. Kosong = data tidak ditandatangani.
    static var hmac: String {
        let s = (Bundle.main.object(forInfoDictionaryKey: "SidikaHmac") as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.hasPrefix("$(") ? "" : s
    }

    static var versi: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

/// HMAC-SHA256 heksadesimal huruf kecil (sama dengan versi Android).
func hmacHex(_ data: String, kunci: String) -> String {
    let k = SymmetricKey(data: Data(kunci.utf8))
    let mac = HMAC<SHA256>.authenticationCode(for: Data(data.utf8), using: k)
    return mac.map { String(format: "%02x", $0) }.joined()
}

/// Literal string JSON/JS yang aman disisipkan ke evaluateJavaScript (padanan JSONObject.quote).
func jsQuote(_ s: String) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed]),
          let t = String(data: d, encoding: .utf8) else { return "\"\"" }
    return t
}

func jsonString(_ obj: Any) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let d = try? JSONSerialization.data(withJSONObject: obj),
          let s = String(data: d, encoding: .utf8) else { return "null" }
    return s
}
