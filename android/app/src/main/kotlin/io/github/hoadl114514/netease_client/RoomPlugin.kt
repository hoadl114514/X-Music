package io.github.hoadl114514.netease_client

import android.content.Context
import android.net.wifi.WifiManager
import android.os.PowerManager
import org.json.JSONObject
import android.os.Handler
import android.os.Looper
import com.netease.nimlib.sdk.NIMClient
import com.netease.nimlib.sdk.Observer
import com.netease.nimlib.sdk.RequestCallback
import com.netease.nimlib.sdk.StatusCode
import com.netease.nimlib.sdk.chatroom.ChatRoomService
import com.netease.nimlib.sdk.chatroom.ChatRoomServiceObserver
import com.netease.nimlib.sdk.chatroom.model.*
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

// 跟随音频引擎的生命周期，Activity 重建时不重复订阅。推送只触发刷新，
// 不直接执行聊天室成员发送的自定义指令。
class RoomPlugin : FlutterPlugin {
    private lateinit var channel: MethodChannel
    private val main = Handler(Looper.getMainLooper())
    private val rooms by lazy { NIMClient.getService(ChatRoomService::class.java) }
    private val events by lazy { NIMClient.getService(ChatRoomServiceObserver::class.java) }
    private var current: Connection? = null
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    private var nimStarted = false

    // 云信只在第一次进房时启动，见 MusicApplication。
    private fun startNim() {
        if (nimStarted) return
        NIMClient.initSDK()
        nimStarted = true
    }

    // CPU 锁：播放时 audio_service 自己有唤醒锁，但等主理人放歌或房间暂停时没有，熄屏后心跳会停，
    // 服务端就把人移出房间。由 Dart 决定持有多久（熄屏暂停只撑几分钟），到时自动放开。
    private fun hold(minutes: Int) {
        if (minutes > 0) {
            cpu?.acquire(minutes * 60 * 1000L)
        } else {
            if (cpu?.isHeld == true) cpu?.release()
        }
    }

    // Wi-Fi 锁：熄屏播放时持有，不然 Wi-Fi 进入省电模式，轮询和心跳会断断续续失败。
    // 亮屏时、熄屏暂停一段时间后由 Dart 放开，让网卡能休眠。
    private fun holdWifi(on: Boolean) {
        if (on) {
            if (wifi?.isHeld != true) wifi?.acquire()
        } else {
            if (wifi?.isHeld == true) wifi?.release()
        }
    }

    private inner class Connection(val room: String, val serial: Int) {
        fun emit(kind: String, payload: String? = null) {
            main.post {
                if (current === this) channel.invokeMethod(kind, payload?.let { listOf(serial, it) } ?: serial)
            }
        }
        // 一批消息合成一次调用：热闹的房间一秒来几十条，逐条跨通道发会占满主线程。
        val messages = Observer<List<ChatRoomMessage>> { batch ->
            var changed = false
            val payloads = ArrayList<String>()
            for (message in batch) {
                if (message.sessionId != room) continue
                val ext = message.remoteExtension
                if (ext.isNullOrEmpty()) changed = true else payloads.add(JSONObject(ext).toString())
            }
            if (changed) emit("changed")
            if (payloads.isNotEmpty()) emitBatch(payloads)
        }
        fun emitBatch(payloads: List<String>) {
            main.post {
                if (current === this) channel.invokeMethod("events", listOf(serial, payloads))
            }
        }
        val status = Observer<ChatRoomStatusChangeData> {
            if (it.roomId == room) when (it.status) {
                StatusCode.LOGINED -> emit("online")
                StatusCode.NET_BROKEN, StatusCode.UNLOGIN, StatusCode.KICKOUT,
                StatusCode.LOGOUT -> emit("offline")
                else -> Unit
            }
        }
        fun observe(on: Boolean) {
            events.observeReceiveMessage(messages, on)
            events.observeOnlineStatus(status, on)
        }
    }

    private fun disconnect() {
        val old = current ?: return
        current = null
        old.observe(false)
        rooms.exitChatRoom(old.room)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        cpu = (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "xmusic:room")
            .apply { setReferenceCounted(false) }
        @Suppress("DEPRECATION")
        wifi = (context.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "xmusic:room")
            .apply { setReferenceCounted(false) }
        channel = MethodChannel(binding.binaryMessenger, "xmusic/room")
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "close" -> disconnect()
                    "hold" -> hold((call.arguments as? Number)?.toInt() ?: if (call.arguments == true) 30 else 0)
                    "holdWifi" -> holdWifi(call.arguments == true)
                    "connect" -> {
                        startNim()
                        disconnect()
                        val connection = Connection(requireNotNull(call.argument<String>("id")),
                            requireNotNull(call.argument<Int>("serial")))
                        val hosts = requireNotNull(call.argument<List<String>>("hosts"))
                        val data = EnterChatRoomData(connection.room)
                        data.appKey = NIMClient.getAppKey()
                        data.nick = call.argument<String>("nick")
                        data.setIndependentMode({ _, _ -> hosts },
                            call.argument<String>("account"), call.argument<String>("token"))
                        current = connection
                        connection.observe(true)
                        rooms.enterChatRoom(data).setCallback(object : RequestCallback<EnterChatRoomResultData> {
                            override fun onSuccess(value: EnterChatRoomResultData?) = connection.emit("online")
                            override fun onFailed(code: Int) = connection.emit("offline")
                            override fun onException(error: Throwable?) = connection.emit("offline")
                        })
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (_: Exception) {
                result.error("im", "云信连接未就绪", null)
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        disconnect()
        hold(0)
        holdWifi(false)
    }
}
