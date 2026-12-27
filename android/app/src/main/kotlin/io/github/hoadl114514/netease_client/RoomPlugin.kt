package io.github.hoadl114514.netease_client

import android.annotation.SuppressLint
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

    // CPU 锁：播放时 audio_service 自己有唤醒锁，但等主理人放歌或房间暂停时没有，熄屏后心跳会停，
    // 服务端就把人移出房间。只在这段时间持有，开始播放或退出房间时释放。
    @SuppressLint("WakelockTimeout")
    private fun hold(on: Boolean) {
        if (on) {
            if (cpu?.isHeld != true) cpu?.acquire()
        } else {
            if (cpu?.isHeld == true) cpu?.release()
        }
    }

    // Wi-Fi 锁：在房间里一直持有，不然熄屏后 Wi-Fi 进入省电模式，轮询和心跳会断断续续失败。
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
        val messages = Observer<List<ChatRoomMessage>> { batch ->
            for (message in batch) {
                if (message.sessionId != room) continue
                val ext = message.remoteExtension
                if (ext.isNullOrEmpty()) {
                    emit("changed")
                } else {
                    emit("event", JSONObject(ext).toString())
                }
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
                    "hold" -> hold(call.arguments == true)
                    "holdWifi" -> holdWifi(call.arguments == true)
                    "connect" -> {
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
        hold(false)
        holdWifi(false)
    }
}
