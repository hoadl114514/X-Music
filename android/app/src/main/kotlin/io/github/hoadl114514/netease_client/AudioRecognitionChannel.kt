package io.github.hoadl114514.netease_client

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 听歌识曲的原生部分：申请权限、录音（麦克风或手机内部声音）、取最近几秒的样本、生成指纹。
 * 识别请求和界面在 Dart 端（lib/audio/song_recognizer.dart）。
 *
 * 错误码：permission（没给麦克风权限）、cancelled（录屏授权被拒）、unsupported（系统版本不够）、failed。
 */
class AudioRecognitionChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val engine = FingerprintEngine(activity.applicationContext)

    /** 正在等权限或录屏授权的 start 调用。 */
    private var pendingStart: MethodChannel.Result? = null
    private var pendingSource: String? = null

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "capabilities" -> result.success(
                    mapOf("mic" to true, "system" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)),
                )
                "start" -> start(call.argument<String>("source") ?: RecognitionService.SOURCE_MIC, result)
                "status" -> result.success(
                    mapOf(
                        "recording" to SongCapture.isRecording,
                        "seconds" to SongCapture.seconds,
                        "level" to SongCapture.level.toDouble(),
                        "peak" to SongCapture.peak.toDouble(),
                    ),
                )
                "snapshot" -> {
                    val seconds = call.argument<Double>("seconds") ?: 3.0
                    Thread {
                        val samples = SongCapture.snapshot(seconds)
                        main.post { result.success(samples) }
                    }.start()
                }
                "fingerprint" -> {
                    val samples = call.argument<FloatArray>("samples")
                    if (samples == null || samples.isEmpty()) {
                        result.error("failed", "没有录到声音", null)
                    } else {
                        engine.generate(samples) { fp, error ->
                            if (fp != null) result.success(fp) else result.error("failed", error, null)
                        }
                    }
                }
                "notifyResult" -> {
                    RecognitionNotifications.result(
                        activity,
                        call.argument<Boolean>("success") == true,
                        call.argument<String>("title") ?: "听歌识曲",
                        call.argument<String>("text") ?: "",
                    )
                    result.success(null)
                }
                "openNotificationSettings" -> {
                    try {
                        RecognitionNotifications.openResultSettings(activity)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(source: String, result: MethodChannel.Result) {
        pendingStart?.error("cancelled", "已取消", null)
        pendingStart = null
        if (source == RecognitionService.SOURCE_SYSTEM && Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", "录制手机内部声音需要 Android 10 及以上", null)
            return
        }
        pendingStart = result
        pendingSource = source
        RecognitionNotifications.clearResult(activity)
        // 录内部声音同样要 RECORD_AUDIO 权限（AudioPlaybackCapture 的要求）。
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
            return
        }
        afterPermission()
    }

    private fun afterPermission() {
        if (pendingSource == RecognitionService.SOURCE_SYSTEM) {
            val manager = activity.getSystemService(MediaProjectionManager::class.java)
            // Android 14+ 可以只共享单个应用；录内部声音要整个屏幕，否则只录得到那个应用。
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
            } else {
                manager.createScreenCaptureIntent()
            }
            try {
                activity.startActivityForResult(intent, PROJECTION_REQUEST)
            } catch (e: Exception) {
                finishStart("failed", "无法打开录制授权：${e.message}")
            }
        } else {
            launchService(RecognitionService.SOURCE_MIC, 0, null)
        }
    }

    private fun launchService(source: String, code: Int, data: Intent?) {
        RecognitionService.onStarted = { error ->
            main.post { if (error == null) finishStart(null, null) else finishStart("failed", error) }
        }
        try {
            RecognitionService.start(activity, source, code, data)
        } catch (e: Exception) {
            RecognitionService.onStarted = null
            finishStart("failed", "无法启动录音服务：${e.message}")
        }
    }

    private fun finishStart(code: String?, message: String?) {
        val r = pendingStart ?: return
        pendingStart = null
        pendingSource = null
        if (code == null) r.success(null) else r.error(code, message, null)
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            afterPermission()
        } else {
            finishStart("permission", "没有麦克风权限")
        }
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PROJECTION_REQUEST) return false
        if (resultCode == Activity.RESULT_OK && data != null) {
            launchService(RecognitionService.SOURCE_SYSTEM, resultCode, data)
        } else {
            finishStart("cancelled", "没有允许录制")
        }
        return true
    }

    fun stop() {
        RecognitionService.onStarted = null
        finishStart("cancelled", "已取消")
        RecognitionService.stop(activity)
        SongCapture.stop()
        engine.release()
    }

    private companion object {
        const val CHANNEL = "netease_client/recognition"
        const val PERMISSION_REQUEST = 1101
        const val PROJECTION_REQUEST = 1102
    }
}
