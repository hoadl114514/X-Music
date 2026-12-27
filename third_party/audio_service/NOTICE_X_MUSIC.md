# X-Music 对 audio_service 的修改

基于 audio_service 0.18.19（MIT 许可，见 LICENSE），只改了安卓端的
`android/src/main/java/com/ryanheise/audioservice/AudioService.java`：

- 原版在 `androidStopForegroundOnPause: false` 时，暂停后一直持有唤醒锁，手机整夜不能休眠。
  改成暂停 30 秒后放开，前台服务和通知保留，耳机和通知栏仍然能恢复播放。

升级 audio_service 时，把 `X-Music` 注释标出的改动搬到新版本上。
