import CoreLocation

/// Lokasi untuk halaman absen (padanan GpsSatelit di Android) lewat CoreLocation.
/// Beda dengan Android: iOS tidak membuka jumlah satelit (sat selalu 0) dan hanya punya satu sumber lokasi gabungan.
/// Penanda lokasi palsu memakai CLLocationSourceInformation.isSimulatedBySoftware (iOS 15+).
final class GpsLokasi: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var fix: CLLocation?
    private var mulaiWaktu: Date?
    private var henti: Timer?
    private(set) var jalan = false
    var berjalan: Bool { jalan }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.pausesLocationUpdatesAutomatically = false
    }

    private var diizinkan: Bool {
        let s = manager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func mulai() {
        henti?.invalidate(); henti = nil
        if jalan { return }
        jalan = true; mulaiWaktu = Date()
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if diizinkan { manager.startUpdatingLocation() }
    }

    /// GPS dibiarkan hangat 3 menit setelah keluar dari halaman absen, lalu dimatikan.
    func tundaBerhenti() {
        henti?.invalidate()
        henti = Timer.scheduledTimer(withTimeInterval: 180, repeats: false) { [weak self] _ in self?.hentiSekarang() }
    }

    func lepas() { henti?.invalidate(); henti = nil; hentiSekarang() }
    func muatUlang() { henti?.invalidate(); henti = nil; hentiSekarang(); mulai() }

    private func hentiSekarang() {
        manager.stopUpdatingLocation()
        jalan = false; mulaiWaktu = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last { fix = l }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if jalan && diizinkan { manager.startUpdatingLocation() }
    }

    private func umurMs(_ l: CLLocation?) -> Int {
        guard let l = l else { return -1 }
        return Int(max(0, Date().timeIntervalSince(l.timestamp)) * 1000)
    }

    private func palsu(_ l: CLLocation) -> Bool { l.sourceInformation?.isSimulatedBySoftware ?? false }

    func statusJson() -> String {
        let u = umurMs(fix)
        let detik = (jalan && mulaiWaktu != nil) ? Int(Date().timeIntervalSince(mulaiWaktu!)) : 0
        let o: [String: Any] = [
            "izin": diizinkan, "aktif": CLLocationManager.locationServicesEnabled(), "jalan": jalan,
            "terlihat": 0, "dipakai": 0, "detik": detik,
            "fix": u >= 0 && u <= 15000, "umur": u,
            "jaringan": true, "sumber": fix == nil ? "" : "gps"
        ]
        return jsonString(o)
    }

    /// Format dan urutan p sama dengan Android: nonce|lat|lng|akurasi|waktuMs|mock|provider|satelit.
    func json(nonce: String) -> String {
        guard let l = fix else { return "null" }
        let en = Locale(identifier: "en_US_POSIX")
        let lat = String(format: "%.7f", locale: en, l.coordinate.latitude)
        let lng = String(format: "%.7f", locale: en, l.coordinate.longitude)
        let acc = String(format: "%.1f", locale: en, l.horizontalAccuracy)
        let waktu = Int64(l.timestamp.timeIntervalSince1970 * 1000)
        let mock = palsu(l)
        let prov = "gps"
        let p = "\(nonce)|\(lat)|\(lng)|\(acc)|\(waktu)|\(mock ? 1 : 0)|\(prov)|0"
        var o: [String: Any] = [
            "lat": Double(lat) ?? 0, "lng": Double(lng) ?? 0, "acc": Double(acc) ?? 0,
            "t": waktu, "age": umurMs(l), "prov": prov, "mock": mock, "sat": 0, "p": p
        ]
        o["alt"] = l.verticalAccuracy >= 0 ? (l.altitude as Any) : (NSNull() as Any)
        o["spd"] = l.speed >= 0 ? (l.speed as Any) : (NSNull() as Any)
        o["sig"] = Konfigurasi.hmac.isEmpty ? "" : hmacHex(p, kunci: Konfigurasi.hmac)
        return jsonString(o)
    }
}
