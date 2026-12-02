import UIKit
import AVFoundation

/// Layar pembuka: memutar benar.mp4 (tanpa suara) dengan teks SELAMAT DATANG di bawahnya, lalu membuka MainViewController.
/// Sentuh layar untuk melewati animasi. Paling lama 4 detik (juga pengaman bila video macet), sama seperti Android.
final class SplashViewController: UIViewController {
    private var player: AVPlayer?
    private var lapisan: AVPlayerLayer?
    private var siapObs: NSKeyValueObservation?
    private var statusObs: NSKeyValueObservation?
    private var selesaiObs: NSObjectProtocol?
    private var lanjut = false
    private let kotakVideo = UIView()
    private let poster = UIImageView()

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    private func huruf(_ nama: String, _ ukuran: CGFloat, _ cadangan: UIFont.Weight) -> UIFont {
        UIFont(name: nama, size: ukuran) ?? UIFont.systemFont(ofSize: ukuran, weight: cadangan)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])

        kotakVideo.translatesAutoresizingMaskIntoConstraints = false
        poster.translatesAutoresizingMaskIntoConstraints = false
        poster.contentMode = .scaleAspectFit
        poster.backgroundColor = .white
        if let p = Bundle.main.path(forResource: "splash_poster", ofType: "jpg") { poster.image = UIImage(contentsOfFile: p) }
        kotakVideo.addSubview(poster)
        NSLayoutConstraint.activate([
            poster.leadingAnchor.constraint(equalTo: kotakVideo.leadingAnchor), poster.trailingAnchor.constraint(equalTo: kotakVideo.trailingAnchor),
            poster.topAnchor.constraint(equalTo: kotakVideo.topAnchor), poster.bottomAnchor.constraint(equalTo: kotakVideo.bottomAnchor),
            kotakVideo.widthAnchor.constraint(equalToConstant: 200), kotakVideo.heightAnchor.constraint(equalToConstant: 268)
        ])

        let judul = UILabel()
        judul.attributedText = NSAttributedString(string: "SELAMAT DATANG", attributes: [
            .font: huruf("RalewayThin-ExtraBold", 30, .heavy), .foregroundColor: UIColor(rgb: 0xEF4B55), .kern: 30 * 0.03
        ])
        let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineHeightMultiple = 1.3
        let sub = UILabel(); sub.numberOfLines = 0
        sub.attributedText = NSAttributedString(string: "SISTEM AKADEMIK\nSMK YADIKA TANJUNGSARI", attributes: [
            .font: huruf("RalewayThin-ExtraBold", 12, .heavy), .foregroundColor: UIColor(rgb: 0x555555), .kern: 12 * 0.055, .paragraphStyle: para
        ])

        let tumpuk = UIStackView(arrangedSubviews: [kotakVideo, judul, sub])
        tumpuk.axis = .vertical; tumpuk.alignment = .center
        tumpuk.setCustomSpacing(6, after: kotakVideo); tumpuk.setCustomSpacing(8, after: judul)
        tumpuk.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tumpuk)

        let build = UILabel(); build.text = "build by"; build.font = huruf("Poppins-Bold", 10, .bold); build.textColor = UIColor(rgb: 0x777777)
        let ra = UILabel(); ra.text = " RA™"; ra.font = huruf("Poppins-Italic", 10, .regular); ra.textColor = UIColor(rgb: 0x777777)
        let baris = UIStackView(arrangedSubviews: [build, ra]); baris.axis = .horizontal
        let hak = UILabel(); hak.text = "© 2026 Inc. SIDIKA Ujian V. \(Konfigurasi.versi) Inc."
        hak.font = huruf("Poppins-Regular", 9, .regular); hak.textColor = UIColor(rgb: 0x999999)
        let kaki = UIStackView(arrangedSubviews: [baris, hak]); kaki.axis = .vertical; kaki.alignment = .center; kaki.spacing = 2
        kaki.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(kaki)

        NSLayoutConstraint.activate([
            tumpuk.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tumpuk.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            kaki.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            kaki.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -22)
        ])

        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(ketuk)))
        mulaiVideo()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.buka() }
    }

    private func mulaiVideo() {
        guard let url = Bundle.main.url(forResource: "benar", withExtension: "mp4") else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.buka() }
            return
        }
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        let l = AVPlayerLayer(player: p)
        l.videoGravity = .resizeAspect
        kotakVideo.layer.insertSublayer(l, at: 0)   // di bawah poster sampai frame pertama tampil
        lapisan = l; player = p

        siapObs = l.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            if layer.isReadyForDisplay { self?.poster.isHidden = true }
        }
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.buka() } }
        }
        selesaiObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.buka() }
        }
        p.play()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        lapisan?.frame = kotakVideo.bounds
    }

    @objc private func ketuk() { buka() }

    private func buka() {
        if lanjut { return }
        lanjut = true
        player?.pause()
        if let o = selesaiObs { NotificationCenter.default.removeObserver(o) }
        guard let w = view.window else { return }
        let utama = MainViewController()
        UIView.transition(with: w, duration: 0.25, options: .transitionCrossDissolve, animations: { w.rootViewController = utama })
    }
}
