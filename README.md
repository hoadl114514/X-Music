<p align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="X-Music">
</p>

<h1 align="center">X-Music</h1>

<p align="center">
  一个基于 Flutter 开发的网易云音乐第三方客户端，采用 <strong>Spotify × Nothing OS</strong> 风格设计，专注纯粹的听歌体验。
</p>

<p align="center">
  <a href="https://github.com/hoadl114514/X-Music/releases/latest">
    <img src="https://img.shields.io/github/v/release/hoadl114514/X-Music?style=flat-square&color=3482FF" alt="Release">
  </a>
  <img src="https://img.shields.io/badge/Platform-Android-3482FF?style=flat-square" alt="Platform">
  <img src="https://img.shields.io/badge/Flutter-3.47+-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter">
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

> 小项目，欢迎在 [Issues](https://github.com/hoadl114514/X-Music/issues) 反馈问题或建议。  
> Releases 提供正式签名的 Android APK。
> 本项目为第三方客户端，与网易云音乐官方无关。本项目仅供学习参考。

---


## 下载与安装

前往 [Releases](https://github.com/hoadl114514/X-Music/releases) 下载最新正式版 Android APK：

- 大多数现代 Android 手机请选择 `arm64-v8a`，不确定架构可选 `universal`。
- 从 `v0.1.0` 起使用正式签名（附 `SHA256SUMS.txt` 校验）；更早的 alpha 版本为 debug 签名，升级前需先卸载旧版。
- 应用启动时会自动检查 GitHub 最新正式版并弹窗提示更新，也可以在「设置 → 关于」中手动检查。

---

## 界面与交互设计

- **界面**：首页并排展示每日推荐和喜欢的音乐，点阵声波标识搭配黑白底色和红色播放控件。支持深浅色、跟随系统、自定义强调色与 Android 壁纸取色。
- **封面取色**：在「设置 → 主题设置」开启「跟随专辑封面」，切歌时背景、卡片和播放控件会平滑变色。没有封面时回到壁纸色或自选色。
- **竖屏锁定 + 横屏播放页**：首页与常规子页锁定竖屏、不受设备自动旋转干扰；进入全屏播放页自动开放横竖屏旋转，横屏切换为左右分栏（左封面与控制，右歌词 / 百科一键切换）。

---

## 核心功能

### 播放与音质
- **高品质播放**：基于 `just_audio` 与 `audio_service`，完整接入通知栏、锁屏、耳机与蓝牙媒体按键（通知栏带喜欢按钮）；支持队列管理、进度拖动、定时关闭、无版权自动跳过与试听提示。
- **完整音质体系**：自动探测当前歌曲实际提供的音质档位（标准 → 超清母带共 9 档），显示码率、采样率、位深与文件大小；支持移动网络独立音质设置。
- **音频输出调校（Android）**：支持选择输出通道、位深（16/24 位整数、32 位浮点）、采样率以及 USB DAC 独占模式（Android 14+）。
- **私人 FM**：默认无限漫游模式，支持推荐 / 熟悉 / 探索 / AI DJ / 运动 / 专注 / 深夜模式与「不喜欢」跳过；可临时切单曲循环，重新打开恢复无限播放。

### 多源逐字歌词与歌曲百科
- **自动换源**：在播放页「更多 → 自动获取顺序」排序或停用来源。未找到歌词或请求失败时会尝试下一个来源。手动切换失败时保留已有歌词。
- **时间校准**：在「更多 → 精细校准」以 50 毫秒为单位调整。偏移按歌曲和歌词来源分别保存，再叠加全局偏移和 Android 当前蓝牙输出的偏移。同名设备共用一份校准，无法识别设备时只用单曲与全局偏移。
- **三源自动调度**：同时支持网易云（YRC 逐字 / LRC 逐行）、[AMLL Hub](https://beta.amllhub.bikonoo.com/)（TTML 逐字，支持背景人声、对唱靠右、注音与段落）和 QQ 音乐（QRC 逐字客户端解密），支持翻译与罗马音开关、来源排序与手动切换、歌词偏移微调。
- **播放页显示**　在播放页右上角「更多」中可开启屏幕常亮，退出播放页后恢复系统休眠设置。横屏时自动隐藏 Android 状态栏。
- **高潮预览**　进度条内直接标出高潮段，播放经过时逐渐点亮。高潮歌词、翻译和罗马音提前着色，唱到时再提亮，默认关闭，可在设置里打开「高潮段落显示」、调整颜色或关闭歌词变色。
- **丝滑滚动与复制**：逐字填色、逐帧平滑滚动、间奏三点呼吸动画；长按单句复制或批量多选复制（可附带翻译 / 罗马音），也支持长按歌名/歌手或自由选字复制。
- **歌曲百科**：播放页右滑（或点击顶部「百科」）查看曲风、标签、语种、BPM、获奖记录、相似推荐、艺人信息与相关歌单。

### 歌单、发现与搜索
- **类 Spotify 收藏面板**：播放页圆圈加号一键打开收藏面板，顶部快速勾选/取消「我喜欢的音乐」，下方直接收藏到其他自建或共享歌单。
- **音乐库与共享歌单**：支持创建普通/隐私/共享歌单、编辑歌单信息与封面、成员管理与邀请链接、查看每首歌的添加者，以及歌单内搜索与批量删除。
- **首页与发现**：每日推荐、我喜欢的音乐、私人 FM、相似歌曲推荐、雷达歌单、歌单广场（分类筛选）、排行榜与最新音乐（按地区浏览）。
- **搜索与听歌识曲**：支持单曲 / 歌单 / 歌手 / 专辑联想搜索与历史管理，搜索结果页按安卓返回手势逐级退回待搜索页；Android 端支持麦克风与内录（Android 10+）听歌识曲。

### 一起听与系统链接直达
- **双人一起听** 支持创建、邀请、切歌、暂停和拖动进度。Android 收到云信通知后读取房间状态，保留存活心跳，不定时查询播放和成员。若服务端未提供聊天室 ID 或实时连接失败，可在房间页手动同步。
- **多人一起听（实验性）** 支持创建邀请制房间、通过邀请加入、恢复已有房间、文字聊天、搜索点歌和查看待播、已播列表。云信断开时每 5 秒刷新多人房间。创建、加入和点歌与关注功能共用网易易盾验证，凭据获取失败时不会提交操作。
- **在应用中打开受支持的链接（Android）**：支持直接点击或拉起网易云网页链接（`music.163.com`、`y.music.163.com`）、短链（`163cn.tv`、`163cn.link`）、一起听链接（`st.music.163.com`）与 `orpheus://` 协议，自动跳转播放单曲、打开歌单/专辑/歌手/用户主页或加入一起听房间（可在系统「应用信息 → 默认打开 → 支持的网址」中勾选启用）。

### 账号、缓存与同步
- **登录方式**：支持网易云 App 扫码登录或粘贴 Cookie（仅保存在本地），未登录也可搜索与试听免费标准音质。
- **全量本地缓存**：边播边存当前音质音频，并缓存封面、歌词、音质信息与歌单/排行数据，断网可浏览音乐库；支持自定义总缓存上限与一键清理。
- **听歌记录与用户主页**：支持同步最近播放与听歌排行计数（可在设置关闭）；支持查看歌手/用户主页、TA 的听歌状态与长按看图保存相册。

---

## 本地运行与构建

环境要求：Flutter `3.47+`（Dart `3.13+`）。

```bash
flutter pub get
flutter run              # 连接 Android 设备或模拟器
```

- **构建正式签名 APK**：在 `android/` 下创建 `key.properties`（已被 `.gitignore` 忽略），配置 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`，执行 `flutter build apk --release`。无此文件时将自动回退为 debug 签名。
- **构建测试包（可与正式版共存）**：执行 `X_MUSIC_TEST_BUILD=1 flutter build apk --release`（或 `--android-project-arg testBuild=true`），产物包名为 `io.github.hoadl114514.netease_client.debug`（桌面名 `X-Music Debug`）。
- **离线检查与测试**：
  ```bash
  flutter analyze
  flutter test           # 全部离线，不访问外网
  ```

---

## 目录结构

```text
lib/
  app/        应用入口、服务装配（AppServices）、外部链接解析（deep_link）、屏幕方向控制、检查更新
  api/        网易云接口（EAPI / WEAPI 加解密、Cookie 管理）
  audio/      播放内核接口、just_audio 实现、系统媒体通知、听歌缓存与听歌识曲
  lyrics/     歌词解析（LRC / YRC / QRC / TTML）、QQ 解密匹配、AMLL 歌词与多源调度
  theme/      颜色、字体与形状规范
  data/       数据模型与格式化工具
  state/      播放器、账号、一起听与本地设置状态管理
  shell/      主框架：折叠顶栏、悬浮迷你播放条、毛玻璃胶囊底栏
  pages/      首页、发现、搜索、登录、设置、歌单/专辑/歌手/用户主页、横竖屏播放页与歌词
  widgets/    通用控件、封面与歌曲行
```

---

## 致谢

- [WXRIW/Lyricify-Lyrics-Helper](https://github.com/WXRIW/Lyricify-Lyrics-Helper)（Apache-2.0）：QQ 音乐歌词接口与 QRC 解密算法。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
