SIDIKA UJIAN untuk iPhone/iPad  v1.6.4  (port dari SIDIKA_UJIAN_ANDROID v1.6.4)
=========================================================================

STATUS: kode ditulis tanpa Mac/Xcode, jadi BELUM pernah dikompilasi atau diuji di iPhone.
Sintaks sudah diperiksa, tetapi kesalahan tipe/API baru ketahuan saat build pertama.
Langkah 1 di bawah (build via GitHub Actions) memang untuk itu: kirim saya log kesalahannya, saya perbaiki.

1. CARA BUILD
   A. Tanpa Mac (cek kompilasi saja): upload folder ini ke repo GitHub, jalankan workflow
      "Cek Build iOS SIDIKA Ujian" (Actions > Run workflow). Hasilnya log build; file IPA TIDAK dibuat.
   B. Dengan Mac + Xcode 15 ke atas:
        brew install xcodegen
        xcodegen generate            (membuat SidikaUjian.xcodeproj)
        open SidikaUjian.xcodeproj
      Pilih Team di Signing & Capabilities, colok iPhone, Run.
   C. Dibagikan ke siswa: Apple Developer Program (sekitar US$99/tahun; lembaga pendidikan bisa mengajukan
      keringanan biaya) lalu Product > Archive > Distribute > TestFlight/App Store. Tidak ada pasang bebas seperti APK.

2. KUNCI HMAC
   Isi kunci (sama dengan "Kunci tanda tangan aplikasi" di web / KUNCI_RAHASIA.txt Android) di file
   Config/Rahasia.lokal.xcconfig:      SIDIKA_HMAC = <kunci>
   File itu diabaikan git. Untuk GitHub Actions isi Secret bernama SIDIKA_HMAC. Kunci ikut tertanam di aplikasi,
   sama seperti di APK. Kosong = bukti perangkat dan lokasi tidak ditandatangani.

3. PEMETAAN FITUR ANDROID -> iOS
   WebView + window.SidikaNative ........ WKWebView + jembatan prompt() sinkron (Jembatan.swift). Nama dan bentuk JSON sama.
   Login cepat sidik jari ............... Face ID/Touch ID + Keychain (.biometryCurrentSet: biometrik baru = kunci hangus)
   Ingat akun saya ...................... Keychain
   Pilih berkas / kamera ................ bawaan WKWebView
   Pemeriksa: root/emulator/USB debug ... jailbreak / simulator / debugger terpasang
   FLAG_SECURE (anti screenshot) ........ TIDAK ADA di iOS. Screenshot hanya DIDETEKSI lalu dilapor (jenis "screenshot");
                                          perekaman/AirPlay terdeteksi -> layar ditutup hitam + kondisi "layar"
   Thumbnail Recent apps ................ ditutup hitam saat app kehilangan fokus
   startLockTask (sematkan layar) ....... Akses Terpandu (diaktifkan siswa, dideteksi) atau AAC (lihat 4)
   Deteksi tab/fokus .................... didEnterBackground -> "tab" + notifikasi; willResignActive 1 detik -> "fokus"
   Overlay / split-screen ............... overlay tidak ada di iOS; split iPad dideteksi (UIRequiresFullScreen juga mematikannya)
   Papan klip / tempel .................. JS: tempel/salin/seret-lepas diblokir dan dilapor; teks panjang sekaligus ditelan; klip dibersihkan
   Layar tetap menyala .................. isIdleTimerDisabled
   Layar dikunci tombol samping ......... tidak dihitung pelanggaran bila iPhone memakai kode sandi (best effort)
   GPS absen ............................ CoreLocation; satelit selalu 0; mock = isSimulatedBySoftware (iOS 15+)
   Pengingat absen 5 menit .............. BGAppRefreshTask (tidak tepat waktu, iOS yang menentukan) + cek saat app dibuka

4. AUTOMATIC ASSESSMENT CONFIGURATION (kunci layar penuh, opsional)
   Butuh entitlement com.apple.developer.automatic-assessment-configuration yang HARUS diminta ke Apple
   (developer.apple.com/contact/request/automatic-assessment-configuration). Setelah disetujui:
   buat file .entitlements berisi entitlement itu, daftarkan di project.yml (entitlements:), dan ubah
   Konfigurasi.pakaiAAC = true. Tanpa itu, jangan diaktifkan. Sementara itu pakai Akses Terpandu.

5. YANG PERLU DICEK DI SISI SERVER (PHP tidak ikut di zip, jadi belum saya lihat)
   - User-Agent iPhone memuat SIDIKA-UJIAN/2 dan SIDIKA-IOS/1. Pastikan cbt_wajib_apk / login.php tidak menolak atau salah
     mengira ini Android, dan bila perlu jangan menuntut "secure=1": iOS selalu mengirim secure=0.
   - Jenis laporan "screenshot" harus dikenali cbt_langgar. Jenis "kondisi" yang dipakai: tab, fokus, split, pin, layar, lingkungan.
   - Absen guru di iPhone: lokasi tanpa jumlah satelit (sat=0). Bila server mewajibkan satelit, absen dari iPhone akan ditolak.

6. PENGATURAN PENTING UNTUK PENGUJIAN
   Konfigurasi.tolakDebugger = true akan menolak ujian saat dijalankan dari Xcode. Ubah ke false hanya untuk uji lokal.
   Simulator selalu ditolak untuk halaman ujian (tolakSimulator).

7. DAFTAR UJI DI iPHONE ASLI (setelah build berhasil)
   [ ] splash tampil lalu login terbuka          [ ] login + Face ID cepat + Ingat akun
   [ ] unggah foto dari kamera/galeri            [ ] buka ujian: layar tetap menyala
   [ ] tempel teks di esai -> ditolak + dilapor  [ ] tekan Home saat ujian -> notifikasi, peringatan, kembali = pulih
   [ ] tarik Pusat Kontrol -> kondisi fokus      [ ] screenshot -> tercatat
   [ ] rekam layar -> layar jadi hitam           [ ] aplikasi switcher tidak menampilkan soal
   [ ] pinWajib: dialog Akses Terpandu muncul    [ ] kunci layar tombol samping bukan pelanggaran
   [ ] alert()/confirm() halaman ujian tampil    [ ] logout lalu login siswa: tidak ada pengingat absen

8. CATATAN
   - Ikon 1024 px dibuat dari ikon Android 432 px (diperbesar). Ganti Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
     bila punya gambar resolusi tinggi.
   - Keyboard "polos" Android tidak ada padanannya; iOS memakai atribut autocorrect/spellcheck off dari JS. Saran kata (QuickType)
     tidak bisa dimatikan penuh di WKWebView (AAC mematikannya).
   - Dikte suara yang memasukkan 3 kata atau lebih sekaligus akan dibaca sebagai tempel.
