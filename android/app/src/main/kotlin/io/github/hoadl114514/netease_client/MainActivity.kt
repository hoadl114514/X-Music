package io.github.hoadl114514.netease_client

import android.Manifest
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// 继承 AudioServiceActivity，让界面和后台播放服务共用同一个 FlutterEngine。
class MainActivity : AudioServiceActivity() {
    private var recognition: AudioRecognitionChannel? = null
    private var linksChannel: MethodChannel? = null
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingLink = extractLink(intent)
        requestNotificationPermission()
        preferHighRefreshRate()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractLink(intent) ?: return
        val ch = linksChannel
        if (ch != null) {
            ch.invokeMethod("onLink", link)
        } else {
            pendingLink = link
        }
    }

    private fun extractLink(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        return intent.dataString?.takeIf { it.isNotBlank() }
    }

    override fun onResume() {
        super.onResume()
        preferHighRefreshRate()
    }

    // 不少系统（ColorOS、MIUI 等）默认只给应用 60Hz，要应用自己声明想用高刷新率。
    // 选当前分辨率下刷新率最高的模式；屏幕不支持高刷时就是当前模式，没有影响。
    private fun preferHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        } ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        if (window.attributes.preferredDisplayModeId == best.modeId) return
        window.attributes = window.attributes.apply { preferredDisplayModeId = best.modeId }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(RoomPlugin::class.java)) flutterEngine.plugins.add(RoomPlugin())
        HighlightChannel.register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setPlayerDisplay" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.argument<Boolean>("keepScreenOn") == true) {
                        window.addFlags(flag)
                    } else {
                        window.clearFlags(flag)
                    }
                    val controller = WindowCompat.getInsetsController(window, window.decorView)
                    val status = WindowInsetsCompat.Type.statusBars()
                    if (call.argument<Boolean>("hideStatusBar") == true) {
                        controller.hide(status)
                    } else {
                        controller.show(status)
                    }
                    result.success(null)
                }
                "lastExit" -> result.success(lastAbnormalExit())
                "backgroundAllowed" -> result.success(backgroundAllowed())
                "requestBackground" -> {
                    requestBackground()
                    result.success(null)
                }
                "openAppSettings" -> {
                    openAppSettings()
                    result.success(null)
                }
                "notificationsEnabled" -> result.success(notificationsEnabled())
                "openNotificationSettings" -> {
                    startActivity(
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        AudioOutputChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        recognition = AudioRecognitionChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        linksChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LINKS_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialLink" -> {
                        val link = pendingLink
                        pendingLink = null
                        result.success(link)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareText" -> {
                    val send = Intent(Intent.ACTION_SEND)
                        .setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                        .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject"))
                    startActivity(Intent.createChooser(send, call.argument<String>("title")))
                    result.success(null)
                }
                "openUrl" -> {
                    val uri = Uri.parse(call.argument<String>("url"))
                    val view = Intent(Intent.ACTION_VIEW, uri)
                    if (uri.scheme == "orpheus" && uri.host == "nm" && uri.path == "/followListenTogether/enter") {
                        view.setPackage("com.netease.cloudmusic")
                    }
                    result.success(
                        try {
                            startActivity(view)
                            true
                        } catch (e: ActivityNotFoundException) {
                            false
                        },
                    )
                }
                "saveImage" -> saveImage(
                    call.argument<ByteArray>("bytes")!!,
                    call.argument<String>("name")!!,
                    call.argument<String>("mime") ?: "image/jpeg",
                    result,
                )
                "saveText" -> saveText(
                    call.argument<String>("text")!!,
                    call.argument<String>("name")!!,
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    // 保存文本文件到 Download/X-Music，返回给用户看的位置。重名时 Android 10+ 由系统自动加序号，
    // 更早的系统自己加。权限处理和 saveImage 一样：没授权就申请并返回 null，授权后再点一次。
    private fun saveText(text: String, name: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 1003)
            result.success(null)
            return
        }
        val main = Handler(Looper.getMainLooper())
        val bytes = text.toByteArray(Charsets.UTF_8)
        Thread {
            try {
                val location: String
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val dir = "${Environment.DIRECTORY_DOWNLOADS}/X-Music"
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, name)
                        put(MediaStore.Downloads.MIME_TYPE, "text/plain")
                        put(MediaStore.Downloads.RELATIVE_PATH, dir)
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("无法创建文件")
                    try {
                        contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                    } catch (e: Exception) {
                        contentResolver.delete(uri, null, null)
                        throw e
                    }
                    location = "$dir/$name"
                } else {
                    @Suppress("DEPRECATION")
                    val dir = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                        "X-Music",
                    )
                    dir.mkdirs()
                    var file = File(dir, name)
                    var n = 1
                    while (file.exists()) {
                        file = File(dir, "${name.substringBeforeLast('.')} ($n).${name.substringAfterLast('.')}")
                        n++
                    }
                    file.writeBytes(bytes)
                    location = "${Environment.DIRECTORY_DOWNLOADS}/X-Music/${file.name}"
                }
                main.post { result.success(location) }
            } catch (e: Exception) {
                main.post { result.error("save_failed", e.message, null) }
            }
        }.start()
    }

    // 保存图片到相册 Pictures/NeteaseClient。Android 10+ 走 MediaStore，不需要权限；
    // 更早的系统要存储权限，没授权就先申请并返回 false，用户授权后再点一次。
    private fun saveImage(bytes: ByteArray, name: String, mime: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 1002)
            result.success(false)
            return
        }
        val main = Handler(Looper.getMainLooper())
        Thread {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, name)
                        put(MediaStore.Images.Media.MIME_TYPE, mime)
                        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/NeteaseClient")
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("无法创建文件")
                    try {
                        contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
                        values.clear()
                        values.put(MediaStore.Images.Media.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                    } catch (e: Exception) {
                        contentResolver.delete(uri, null, null)
                        throw e
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val dir = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                        "NeteaseClient",
                    )
                    dir.mkdirs()
                    val file = File(dir, name)
                    file.writeBytes(bytes)
                    @Suppress("DEPRECATION")
                    sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, android.net.Uri.fromFile(file)))
                }
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("save_failed", e.message, null) }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (recognition?.onRequestPermissionsResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (recognition?.onActivityResult(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        // 界面没了录音也就没人用了；不然前台服务和录屏授权会一直挂着。
        if (isFinishing) recognition?.stop()
        super.onDestroy()
    }

    // 最近一次异常退出（崩溃、无响应、内存不足等）的系统记录，给用户反馈问题用。
    // 用户自己划掉、应用更新等正常退出不算。Android 11 起才有。
    private fun lastAbnormalExit(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val exits = getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(packageName, 0, 10)
        val exit = exits.firstOrNull { it.processName == packageName && it.reason in EXIT_NAMES } ?: return null
        val time = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date(exit.timestamp))
        val trace = try {
            // 本机崩溃的记录是二进制格式，只有无响应的记录是文本。
            if (exit.reason == ApplicationExitInfo.REASON_ANR) {
                exit.traceInputStream?.bufferedReader()?.use { it.readText().take(8000) }
            } else {
                null
            }
        } catch (_: java.io.IOException) {
            null
        }
        return listOfNotNull(
            "$time ${EXIT_NAMES[exit.reason]}",
            "status=${exit.status} importance=${exit.importance} pss=${exit.pss / 1024}MB rss=${exit.rss / 1024}MB",
            exit.description,
            trace,
        ).joinToString("\n")
    }

    private fun backgroundAllowed(): Boolean =
        getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)

    // 弹出系统的「允许始终在后台运行」对话框；系统没有这个页面时打开应用详情。
    @SuppressLint("BatteryLife")
    private fun requestBackground() {
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                ),
            )
        } catch (_: ActivityNotFoundException) {
            openAppSettings()
        }
    }

    // 应用详情页：各家系统的自启动、耗电管理开关都从这里进。
    private fun openAppSettings() {
        startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
        )
    }

    private fun notificationsEnabled(): Boolean =
        getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    // Android 13+ 通知权限默认关闭，audio_service 不会主动申请。没有这个权限媒体通知发不出来，
    // HyperOS 等系统的控制中心、锁屏也就看不到播放卡片。没授权就在启动时申请；
    // 用户拒绝两次后系统不再弹窗，只能从设置页的入口跳到系统设置打开。
    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
    }

    private companion object {
        val EXIT_NAMES = mapOf(
            ApplicationExitInfo.REASON_CRASH to "程序崩溃",
            ApplicationExitInfo.REASON_CRASH_NATIVE to "本机代码崩溃",
            ApplicationExitInfo.REASON_ANR to "无响应",
            ApplicationExitInfo.REASON_LOW_MEMORY to "系统内存不足，后台被结束",
            ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE to "占用资源过多，被系统结束",
            ApplicationExitInfo.REASON_SIGNALED to "被系统信号结束",
            ApplicationExitInfo.REASON_INITIALIZATION_FAILURE to "启动失败",
            ApplicationExitInfo.REASON_DEPENDENCY_DIED to "依赖的进程退出",
            ApplicationExitInfo.REASON_OTHER to "被系统结束",
        )
        const val CHANNEL = "netease_client/system_media"
        const val SHARE_CHANNEL = "netease_client/share"
        const val LINKS_CHANNEL = "netease_client/links"
    }
}
