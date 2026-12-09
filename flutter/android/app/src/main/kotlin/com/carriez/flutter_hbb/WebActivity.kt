package com.carriez.flutter_hbb

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout

// Açılış ekranı: tarayıcıdaki Uzak arayüzü (uzak.vargun.net/web). Telefonu paylaşma ve
// ayarlar için asıl uygulama (MainActivity) menüdeki "Bu cihazı paylaş" ile açılır.
class WebActivity : Activity() {
    private val adres = "https://uzak.vargun.net/web/"
    private val dosyaKodu = 7
    private lateinit var web: WebView
    private lateinit var kok: FrameLayout
    private var dosyaGeri: ValueCallback<Array<Uri>>? = null
    private var hata = false

    inner class Kopru {
        @JavascriptInterface
        fun paylas() {
            runOnUiThread { startActivity(Intent(this@WebActivity, MainActivity::class.java)) }
        }
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.statusBarColor = Color.BLACK
        window.navigationBarColor = Color.BLACK

        kok = FrameLayout(this)
        kok.setBackgroundColor(Color.BLACK)
        web = WebView(this)
        web.setBackgroundColor(Color.BLACK)
        kok.addView(web, FrameLayout.LayoutParams(-1, -1))
        setContentView(kok)

        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            setSupportZoom(false)
            builtInZoomControls = false
            useWideViewPort = true
            loadWithOverviewMode = true
            userAgentString = "$userAgentString UzakAndroid"
        }
        web.addJavascriptInterface(Kopru(), "UzakAndroid")

        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest): Boolean {
                val u = r.url
                val ic = (u.scheme == "https" || u.scheme == "http") && (u.host?.endsWith("vargun.net") == true)
                if (ic) return false
                try { startActivity(Intent(Intent.ACTION_VIEW, u)) } catch (_: Exception) {}
                return true
            }

            override fun onReceivedError(v: WebView, r: WebResourceRequest, e: WebResourceError) {
                if (r.isForMainFrame) hataGoster()
            }
        }

        web.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(
                v: WebView, geri: ValueCallback<Array<Uri>>, p: FileChooserParams
            ): Boolean {
                dosyaGeri?.onReceiveValue(null)
                dosyaGeri = geri
                return try {
                    startActivityForResult(p.createIntent(), dosyaKodu); true
                } catch (_: Exception) {
                    dosyaGeri = null; false
                }
            }
        }

        tamEkran()
        if (b != null) web.restoreState(b) else web.loadUrl(adres)
    }

    private fun tamEkran() {
        if (Build.VERSION.SDK_INT >= 28) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.let {
                it.hide(WindowInsets.Type.systemBars())
                it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
            // Çentik payı ve klavye yüksekliği kadar boşluk (sayfa klavyenin altında kalmasın).
            kok.setOnApplyWindowInsetsListener { v, i ->
                val cu = i.getInsets(WindowInsets.Type.displayCutout())
                val ime = i.getInsets(WindowInsets.Type.ime())
                v.setPadding(cu.left, cu.top, cu.right, maxOf(cu.bottom, ime.bottom))
                WindowInsets.CONSUMED
            }
        } else {
            @Suppress("DEPRECATION")
            kok.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                or View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_LAYOUT_STABLE)
        }
    }

    private fun hataGoster() {
        hata = true
        val html = "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'>" +
            "<body style='margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;" +
            "justify-content:center;background:#0b0f16;color:#e6ebf2;font:17px sans-serif;text-align:center;gap:16px'>" +
            "<div style='font-size:22px;font-weight:600'>Bağlantı yok</div>" +
            "<div style='opacity:.7;max-width:320px'>İnternete bağlanınca tekrar dene.</div>" +
            "<a href='$adres' style='padding:12px 28px;border-radius:12px;background:#3b82f6;color:#fff;" +
            "text-decoration:none;font-weight:600'>Tekrar dene</a></body>"
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null)
    }

    override fun onResume() {
        super.onResume()
        web.onResume()
        if (hata) { hata = false; web.loadUrl(adres) }
    }

    override fun onPause() {
        web.onPause()
        super.onPause()
    }

    override fun onWindowFocusChanged(f: Boolean) {
        super.onWindowFocusChanged(f)
        if (f) tamEkran()
    }

    override fun onSaveInstanceState(b: Bundle) {
        super.onSaveInstanceState(b)
        web.saveState(b)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(kod: Int, sonuc: Int, veri: Intent?) {
        if (kod == dosyaKodu && dosyaGeri != null) {
            dosyaGeri?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(sonuc, veri))
            dosyaGeri = null
            return
        }
        super.onActivityResult(kod, sonuc, veri)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (web.canGoBack()) web.goBack() else super.onBackPressed()
    }
}
