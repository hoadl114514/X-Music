package io.github.hoadl114514.netease_client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * 听歌识曲的通知。两个渠道都是「重要」级别：锁屏上显示完整内容，并且以横幅弹出。
 *
 * - 进行中：前台服务的常驻通知，静音，只在开始时弹一次横幅。
 * - 识别结果：识别成功 / 失败各发一条，带提示音，点开回到应用。
 */
object RecognitionNotifications {
    private const val PROGRESS_CHANNEL = "io.github.hoadl114514.netease_client.recognition.progress"
    private const val RESULT_CHANNEL = "io.github.hoadl114514.netease_client.recognition.result"

    // 第一版用过的低重要性渠道；渠道的重要性建好后改不了，只能删掉换新的。
    private const val LEGACY_CHANNEL = "io.github.hoadl114514.netease_client.recognition"

    const val PROGRESS_ID = 4107
    private const val RESULT_ID = 4108

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.deleteNotificationChannel(LEGACY_CHANNEL)
        nm.createNotificationChannel(
            NotificationChannel(PROGRESS_CHANNEL, "听歌识曲进行中", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "正在识别时的常驻通知"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(RESULT_CHANNEL, "听歌识曲结果", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "识别成功或失败时提醒"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
    }

    private fun builder(context: Context, channel: String): Notification.Builder {
        ensureChannels(context)
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        return b.setSmallIcon(R.drawable.ic_stat_music)
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
    }

    fun progress(context: Context, system: Boolean): Notification =
        builder(context, PROGRESS_CHANNEL)
            .setContentTitle("正在听歌识曲")
            .setContentText(if (system) "正在录制手机内部播放的声音" else "正在通过麦克风收听")
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()

    /** 识别结果。没有通知权限时系统会直接丢掉，不用另外判断。 */
    fun result(context: Context, success: Boolean, title: String, text: String) {
        val n = builder(context, RESULT_CHANNEL)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setCategory(if (success) Notification.CATEGORY_STATUS else Notification.CATEGORY_ERROR)
            .setAutoCancel(true)
            .apply { if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) setDefaults(Notification.DEFAULT_ALL) }
            .build()
        context.getSystemService(NotificationManager::class.java).notify(RESULT_ID, n)
    }

    /**
     * 打开「听歌识曲结果」渠道的系统设置页。ColorOS、OriginOS 等系统不管渠道重要性，
     * 第三方应用的横幅通知默认关闭，应用也没法自己打开，只能让用户去这里勾选。
     */
    fun openResultSettings(context: Context) {
        ensureChannels(context)
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(android.provider.Settings.EXTRA_CHANNEL_ID, RESULT_CHANNEL)
        } else {
            Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(android.net.Uri.fromParts("package", context.packageName, null))
        }
        context.startActivity(intent)
    }

    fun clearResult(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(RESULT_ID)
    }
}
