package io.github.hoadl114514.netease_client

import android.app.Application
import com.netease.nimlib.sdk.NIMClient
import com.netease.nimlib.sdk.SDKOptions

class MusicApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // 只登记配置，不启动云信。真正进一起听房间时才由 RoomPlugin 调 initSDK，
        // 不进房间就不会拉起云信的 :core 进程和它的保活服务。
        val options = SDKOptions().apply {
            appKey = "3a6a3e48f6854dfa4e4464f3bdaec3b4"
            openLog = false
            consoleLogEnabled = false
            reportImLog = false
            // 不给云信进程提权保活，退出房间后系统可以正常回收。
            improveSDKProcessPriority = false
        }
        NIMClient.config(this, null, options)
    }
}
