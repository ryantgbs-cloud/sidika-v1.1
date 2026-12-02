import Foundation
import Security
import LocalAuthentication

/// Penyimpanan Keychain. Dua pemakaian:
///  - LoginCepat: password terkunci biometrik (padanan kunci Android Keystore + BiometricPrompt)
///  - Akun: "Ingat akun saya" tanpa biometrik (padanan sidika_akun_key)
enum Brankas {
    static func simpan(layanan: String, data: Data, kontrol: SecAccessControl?) -> Bool {
        hapus(layanan: layanan)
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: layanan,
            kSecAttrAccount as String: "akun",
            kSecValueData as String: data
        ]
        if let k = kontrol { q[kSecAttrAccessControl as String] = k }
        else { q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func hapus(layanan: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: layanan,
            kSecAttrAccount as String: "akun"
        ]
        SecItemDelete(q as CFDictionary)
    }

    /// konteks != nil: item terkunci biometrik, sistem menampilkan Face ID/Touch ID. Dijalankan di utas latar.
    static func baca(layanan: String, konteks: LAContext?, selesai: @escaping (Data?, OSStatus) -> Void) {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: layanan,
            kSecAttrAccount as String: "akun",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let k = konteks { q[kSecUseAuthenticationContext as String] = k }
        DispatchQueue.global(qos: .userInitiated).async {
            var hasil: AnyObject?
            let st = SecItemCopyMatching(q as CFDictionary, &hasil)
            DispatchQueue.main.async { selesai(hasil as? Data, st) }
        }
    }

    static func ada(layanan: String) -> Bool {
        let ctx = LAContext()
        ctx.interactionNotAllowed = true   // hanya memeriksa keberadaan item, tanpa memunculkan Face ID
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: layanan,
            kSecAttrAccount as String: "akun",
            kSecUseAuthenticationContext as String: ctx
        ]
        let st = SecItemCopyMatching(q as CFDictionary, nil)
        return st == errSecSuccess || st == errSecInteractionNotAllowed
    }
}

/// Login cepat dengan Face ID / Touch ID. Kunci ikut tidak berlaku bila biometrik baru ditambahkan (.biometryCurrentSet), seperti Android.
enum LoginCepat {
    private static let layanan = "id.sch.smksyadika.ujian.cepat"
    private static let kunciUsername = "cepat_un"

    enum Hasil { case berhasil(String, String), dibatalkan, hilang }

    static var bisaBiometrik: Bool {
        var e: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e)
    }

    static var terdaftar: Bool {
        UserDefaults.standard.string(forKey: kunciUsername) != nil && Brankas.ada(layanan: layanan)
    }

    static func username() -> String? { UserDefaults.standard.string(forKey: kunciUsername) }

    static func aktifkan(u: String, p: String, selesai: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Batal"
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Aktifkan login cepat") { ok, _ in
            DispatchQueue.main.async {
                guard ok else { selesai(false); return }
                var err: Unmanaged<CFError>?
                guard let kontrol = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &err),
                      let data = try? JSONSerialization.data(withJSONObject: ["u": u, "p": p]) else { selesai(false); return }
                let sukses = Brankas.simpan(layanan: layanan, data: data, kontrol: kontrol)
                if sukses { UserDefaults.standard.set(u, forKey: kunciUsername) }
                selesai(sukses)
            }
        }
    }

    static func baca(selesai: @escaping (Hasil) -> Void) {
        let ctx = LAContext()
        ctx.localizedReason = "Masuk ke SIDIKA"
        ctx.localizedCancelTitle = "Batal"
        Brankas.baca(layanan: layanan, konteks: ctx) { data, st in
            if let d = data,
               let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
               let u = j["u"] as? String, let p = j["p"] as? String {
                selesai(.berhasil(u, p)); return
            }
            // dibatalkan pengguna / gagal verifikasi: kunci tetap; item tidak ditemukan (mis. biometrik baru ditambahkan): hapus
            if st == errSecUserCanceled || st == errSecAuthFailed || st == errSecInteractionNotAllowed { selesai(.dibatalkan) }
            else { selesai(.hilang) }
        }
    }

    static func hapus() {
        Brankas.hapus(layanan: layanan)
        UserDefaults.standard.removeObject(forKey: kunciUsername)
    }
}

/// "Ingat akun saya": username+password tersimpan di Keychain dan diisikan ke form login berikutnya.
enum Akun {
    private static let layanan = "id.sch.smksyadika.ujian.akun"

    static func simpan(_ u: String, _ p: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["u": u, "p": p]) else { return }
        _ = Brankas.simpan(layanan: layanan, data: data, kontrol: nil)
    }

    static func hapus() { Brankas.hapus(layanan: layanan) }

    /// Sinkron (item tanpa biometrik, cepat). nil bila belum ada.
    static func baca() -> (String, String)? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: layanan,
            kSecAttrAccount as String: "akun",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var hasil: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &hasil) == errSecSuccess,
              let d = hasil as? Data,
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let u = j["u"] as? String, let p = j["p"] as? String else { hapus(); return nil }
        return (u, p)
    }
}
