package io.github.hoadl114514.netease_client

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.JavascriptInterface
import android.webkit.WebView
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * 听歌识曲的音频指纹。
 *
 * 网易云的指纹算法只有官方 Chrome 扩展里编译好的 WASM（assets/afp/，来源见 THIRD_PARTY_NOTICES.md），
 * 这里在一个不显示的 WebView 里跑它：8 kHz 单声道浮点 PCM 进去，Base64 指纹出来。
 * 所有方法都在主线程调用。
 */
class FingerprintEngine(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())
    private var webView: WebView? = null
    private var ready = false
    private val waiting = mutableListOf<() -> Unit>()
    private val pending = mutableMapOf<Int, (String?, String?) -> Unit>()
    private var nextId = 1

    @SuppressLint("SetJavaScriptEnabled")
    private fun ensure() {
        if (webView != null) return
        val view = WebView(context)
        view.settings.javaScriptEnabled = true
        view.settings.allowFileAccess = true
        view.addJavascriptInterface(Bridge(), "AfpBridge")
        view.loadUrl("file:///android_asset/afp/index.html")
        webView = view
    }

    /** [samples]：8 kHz 单声道。[callback] 的参数是（指纹, 错误信息），在主线程回调。 */
    fun generate(samples: FloatArray, callback: (String?, String?) -> Unit) {
        ensure()
        val id = nextId++
        pending[id] = callback
        // 指纹几百毫秒就能算完；页面没加载出来或 WebView 卡死时别让界面一直转圈。
        main.postDelayed({ pending.remove(id)?.invoke(null, "生成指纹超时") }, 20_000)
        val bytes = ByteBuffer.allocate(samples.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        bytes.asFloatBuffer().put(samples)
        val b64 = Base64.encodeToString(bytes.array(), Base64.NO_WRAP)
        val run: () -> Unit = {
            if (pending.containsKey(id)) webView?.evaluateJavascript("runFP($id, '$b64')", null)
        }
        if (ready) run() else waiting += run
    }

    fun release() {
        webView?.destroy()
        webView = null
        ready = false
        for (cb in pending.values) cb(null, "已取消")
        pending.clear()
        waiting.clear()
    }

    private inner class Bridge {
        @JavascriptInterface
        fun onReady() {
            main.post {
                ready = true
                val queued = waiting.toList()
                waiting.clear()
                queued.forEach { it() }
            }
        }

        @JavascriptInterface
        fun onResult(id: Int, fp: String) {
            main.post { pending.remove(id)?.invoke(fp, null) }
        }

        @JavascriptInterface
        fun onError(id: Int, message: String) {
            main.post { pending.remove(id)?.invoke(null, message) }
        }
    }
}
