package io.github.hoadl114514.netease_client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * 听歌识曲录音用的前台服务。
 *
 * 录手机内部声音要 MediaProjection，Android 10+ 规定必须在 mediaProjection 类型的前台服务里拿；
 * 同时声明 microphone 类型，切到别的应用（比如去视频应用里放歌）时录音不会被系统掐掉。
 * 结果通过 [onStarted] 回调给 [AudioRecognitionChannel]。
 */
class RecognitionService : Service() {
    private var projection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val source = intent?.getStringExtra(EXTRA_SOURCE) ?: SOURCE_MIC
        val system = source == SOURCE_SYSTEM
        // 上一次的录制还没结束（连续点了两次）：先安静地收掉，不要触发 onStop 把这次也停了。
        SongCapture.stop()
        releaseProjection()
        try {
            startForegroundCompat(system)
        } catch (e: Exception) {
            finish("前台服务启动失败：${e.message}")
            return START_NOT_STICKY
        }
        try {
            if (system) {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) throw IllegalStateException("需要 Android 10 及以上")
                val code = intent!!.getIntExtra(EXTRA_RESULT_CODE, 0)
                @Suppress("DEPRECATION")
                val data: Intent = (
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(EXTRA_RESULT_DATA)
                    }
                    ) ?: throw IllegalStateException("没有拿到录制授权")
                val manager = getSystemService(MediaProjectionManager::class.java)
                val p = manager.getMediaProjection(code, data) ?: throw IllegalStateException("没有拿到录制授权")
                // 用户在通知栏 / 状态栏点了停止共享：跟着结束录音。
                val cb = object : MediaProjection.Callback() {
                    override fun onStop() {
                        SongCapture.stop()
                        stopSelf()
                    }
                }
                p.registerCallback(cb, Handler(Looper.getMainLooper()))
                projection = p
                projectionCallback = cb
                SongCapture.startPlayback(p)
            } else {
                SongCapture.startMic()
            }
            finish(null)
        } catch (e: Exception) {
            finish(e.message ?: "录音失败")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun finish(error: String?) {
        val cb = onStarted
        onStarted = null
        cb?.invoke(error)
    }

    private fun releaseProjection() {
        val p = projection ?: return
        projectionCallback?.let { p.unregisterCallback(it) }
        projectionCallback = null
        projection = null
        p.stop()
    }

    override fun onDestroy() {
        SongCapture.stop()
        releaseProjection()
        super.onDestroy()
    }

    private fun startForegroundCompat(system: Boolean) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "听歌识曲", NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                },
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_music)
            .setContentTitle("正在听歌识曲")
            .setContentText(if (system) "正在录制手机内部播放的声音" else "正在通过麦克风收听")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        // microphone 类型是 Android 11 才有的；Android 10 上录麦克风不需要声明类型。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val type = if (system) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            startForeground(NOTIFICATION_ID, notification, type)
        } else if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q && system) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    companion object {
        const val SOURCE_MIC = "mic"
        const val SOURCE_SYSTEM = "system"
        private const val EXTRA_SOURCE = "source"
        private const val EXTRA_RESULT_CODE = "resultCode"
        private const val EXTRA_RESULT_DATA = "resultData"
        private const val CHANNEL_ID = "io.github.hoadl114514.netease_client.recognition"
        private const val NOTIFICATION_ID = 4107

        /** 录音开始（参数为 null）或失败（错误信息）时回调一次，在服务所在的主线程。 */
        @Volatile var onStarted: ((String?) -> Unit)? = null

        fun start(context: Context, source: String, resultCode: Int = 0, data: Intent? = null) {
            val intent = Intent(context, RecognitionService::class.java)
                .putExtra(EXTRA_SOURCE, source)
                .putExtra(EXTRA_RESULT_CODE, resultCode)
            if (data != null) intent.putExtra(EXTRA_RESULT_DATA, data)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, RecognitionService::class.java))
        }
    }
}
