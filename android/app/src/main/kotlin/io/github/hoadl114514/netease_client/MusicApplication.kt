package io.github.hoadl114514.netease_client

import android.app.Application
import com.netease.nimlib.sdk.NIMClient
import com.netease.nimlib.sdk.SDKOptions

class MusicApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val options = SDKOptions().apply {
            appKey = "3a6a3e48f6854dfa4e4464f3bdaec3b4"
            openLog = false
            consoleLogEnabled = false
            reportImLog = false
        }
        NIMClient.init(this, null, options)
    }
}
