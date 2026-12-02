import Foundation

/// Skrip yang disuntikkan ke setiap halaman. WKWebView tidak punya addJavascriptInterface sinkron seperti Android,
/// jadi window.SidikaNative dibuat di JS dan setiap panggilan dikirim lewat window.prompt() khusus yang ditangkap
/// MainViewController (runJavaScriptTextInputPanelWithPrompt). Cara ini sinkron (nilai kembali langsung tersedia),
/// kunci HMAC tetap di sisi native, dan hanya dijawab bila halaman berasal dari host SIDIKA.
enum Jembatan {
    static let awalan = "__SIDIKA__"

    static let skrip = #"""
    (function () {
      if (window.SidikaNative) return;
      function c(m, a) {
        try {
          var r = window.prompt('__SIDIKA__' + m, JSON.stringify(a || []));
          return (r === null || r === undefined) ? '' : String(r);
        } catch (e) { return ''; }
      }
      window.SidikaNative = {
        status: function () { return c('status'); },
        lokasi: function (n) { return c('lokasi', [String(n)]); },
        gpsStatus: function () { return c('gpsStatus'); },
        absenSelesai: function () { c('absenSelesai'); },
        peran: function (p) { c('peran', [String(p)]); },
        ujianAturan: function (j) { c('ujianAturan', [String(j)]); },
        ujianBukti: function (n) { return c('ujianBukti', [String(n)]); },
        ujianInfo: function () { return c('ujianInfo'); },
        muatUlangGps: function () { c('muatUlangGps'); },
        bukaPengaturanLokasi: function () { c('bukaPengaturan'); },
        bukaPengaturanAplikasi: function () { c('bukaPengaturan'); },
        cepatTersedia: function () { return c('cepatTersedia') === '1'; },
        masukCepat: function () { c('masukCepat'); },
        akunSubmit: function (u, p, i) { c('akunSubmit', [String(u), String(p), !!i]); },
        tawarkanSimpan: function (u, p) { c('tawarkanSimpan', [String(u), String(p)]); }
      };
      // Lokasi dari peramban ditolak: lokasi absen dibaca aplikasi lewat SidikaNative.lokasi() (sama seperti Android).
      try {
        var g = navigator.geolocation;
        if (g) {
          var tolak = function (ok, err) { if (err) setTimeout(function () { err({ code: 1, message: 'Lokasi dibaca oleh aplikasi' }); }, 0); };
          g.getCurrentPosition = tolak;
          g.watchPosition = function (a, b) { tolak(a, b); return 0; };
          g.clearWatch = function () {};
        }
      } catch (e) {}
    })();
    """#

    /// Lapisan pengaman halaman ujian (padanan WebUjian + IcJaga di Android): aktif hanya di halaman cbt_kerjakan.
    /// Menolak tempel/salin/seret-lepas, mematikan pilih-teks dan menu tekan-lama, menelan teks panjang yang masuk sekaligus,
    /// lalu melapor lewat window.SidikaUjian.lapor (aturan blokir tetap di server).
    static let skripJagaUjian = #"""
    (function () {
      if (window.__sidikaJaga) return;
      window.__sidikaJaga = 1;
      var AMBANG_KUAT = 25;
      function ujian() { try { return (location.pathname || '').toLowerCase().indexOf('cbt_kerjakan') >= 0; } catch (e) { return false; } }
      function lapor(j, d) { try { if (window.SidikaUjian && window.SidikaUjian.lapor) window.SidikaUjian.lapor(j, d || ''); } catch (e) {} }
      function hitung(t) { var n = 0; for (var i = 0; i < t.length; i++) { var k = t.charCodeAt(i); if (k >= 0xD800 && k <= 0xDBFF) i++; n++; } return n; }
      function kata(t) { var s = String(t).replace(/^\s+|\s+$/g, ''); return s ? s.split(/\s+/).length : 0; }

      function pasangGaya() {
        if (!ujian()) return;
        try {
          document.documentElement.classList.add('sidika-ujian');
          var st = document.createElement('style');
          st.textContent = 'html.sidika-ujian,html.sidika-ujian *{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important}' +
            'html.sidika-ujian input,html.sidika-ujian textarea,html.sidika-ujian [contenteditable],html.sidika-ujian [contenteditable] *{-webkit-user-select:text!important;user-select:text!important}';
          (document.head || document.documentElement).appendChild(st);
        } catch (e) {}
      }
      function aturKolom(root) {
        try {
          var els = root.querySelectorAll('input,textarea,[contenteditable]');
          for (var i = 0; i < els.length; i++) {
            var el = els[i];
            el.setAttribute('autocorrect', 'off'); el.setAttribute('autocomplete', 'off');
            el.setAttribute('autocapitalize', 'off'); el.setAttribute('spellcheck', 'false');
          }
        } catch (e) {}
      }
      document.addEventListener('DOMContentLoaded', function () {
        pasangGaya();
        if (ujian()) {
          aturKolom(document);
          try { new MutationObserver(function () { aturKolom(document); }).observe(document.documentElement, { childList: true, subtree: true }); } catch (e) {}
        }
      });

      document.addEventListener('paste', function (e) { if (!ujian()) return; e.preventDefault(); e.stopPropagation(); lapor('tempel', 'perintah tempel'); }, true);
      document.addEventListener('copy', function (e) { if (!ujian()) return; e.preventDefault(); lapor('salin', 'perintah salin'); }, true);
      document.addEventListener('cut', function (e) { if (!ujian()) return; e.preventDefault(); lapor('salin', 'perintah potong'); }, true);
      document.addEventListener('contextmenu', function (e) { if (ujian()) e.preventDefault(); }, true);
      document.addEventListener('dragstart', function (e) { if (ujian()) e.preventDefault(); }, true);
      document.addEventListener('drop', function (e) { if (!ujian()) return; e.preventDefault(); lapor('tempel', 'seret-lepas'); }, true);
      document.addEventListener('beforeinput', function (e) {
        if (!ujian()) return;
        var t = e.inputType || '';
        if (t === 'insertFromPaste' || t === 'insertFromPasteAsQuotation' || t === 'insertFromDrop' || t === 'insertFromYank') {
          e.preventDefault(); lapor('tempel', 'papan klip (' + t + ')'); return;
        }
        var d = e.data;
        if (typeof d === 'string' && t !== 'insertCompositionText' && t !== 'insertReplacementText') {
          var n = hitung(d);
          if (n >= AMBANG_KUAT || kata(d) >= 3) { e.preventDefault(); lapor('tempel', n + ' karakter (papan ketik)'); }
        }
      }, true);
    })();
    """#
}
