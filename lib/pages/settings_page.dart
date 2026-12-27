import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app.dart';
import '../app/app_info.dart';
import '../audio/audio_cache.dart';
import '../audio/audio_output.dart';
import '../audio/listen_cache.dart';
import '../audio/system_media.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../state/account_controller.dart';
import '../state/player_controller.dart';
import '../state/settings.dart';
import '../theme/app_theme.dart';

import '../widgets/app_dialog.dart';
import '../widgets/custom_color.dart';
import '../theme/highlight_color.dart';
import '../widgets/share.dart';
import 'export_page.dart';
import 'login_page.dart';
import 'lyric_sources_page.dart';
import 'music/nav.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final account = AccountScope.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => ListView(
        children: [
          _Section(
            title: '账号',
            children: [
              if (account.profile case final p?)
                ListTile(
                  leading: const Icon(Icons.person_rounded),
                  title: Text(p.nickname),
                  subtitle: Text('UID ${p.userId}${p.vipType > 0 ? ' · 会员' : ''}'),
                  trailing: TextButton(
                    onPressed: account.busy ? null : account.logout,
                    child: const Text('退出登录'),
                  ),
                ),
              if (account.isLoggedIn) ...[
                ListTile(
                  leading: const Icon(Icons.playlist_play_rounded),
                  title: const Text('导出歌曲列表'),
                  subtitle: const Text('把喜欢的音乐、歌单、听歌记录存成 txt，方便导入其他平台'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => ExportPage.open(context),
                ),
                ListTile(
                  leading: const Icon(Icons.cookie_outlined),
                  title: const Text('导出 Cookie'),
                  subtitle: const Text('复制当前登录的 Cookie，请勿泄露给他人'),
                  onTap: () => exportCookie(context),
                ),
              ] else
                ListTile(
                  leading: const Icon(Icons.login_rounded),
                  title: const Text('登录账号'),
                  subtitle: const Text('扫码或 Cookie；未登录时只能播放免费歌曲'),
                  onTap: () => LoginPage.open(context),
                ),
            ],
          ),
          _Section(
            title: '外观',
            children: [
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('主题设置'),
                subtitle: Text(settings.themeMode.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => ThemeSettingsPage.open(context),
              ),
            ],
          ),
          _Section(
            title: '播放',
            children: [
              ListTile(
                leading: const Icon(Icons.high_quality_rounded),
                title: const Text('默认音质'),
                subtitle: const Text('歌曲没有这一档时，自动选它有的最高档'),
                trailing: AppDropdown<AudioQuality>(
                  value: settings.preferredQuality,
                  onChanged: (q) {
                    if (q != null) settings.preferredQuality = q;
                  },
                  items: [
                    for (final q in AudioQuality.values)
                      DropdownMenuItem(value: q, child: Text(q.label)),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.signal_cellular_alt_rounded),
                title: const Text('移动网络播放音质'),
                subtitle: const Text('用流量时请求这一档，省流量'),
                trailing: AppDropdown<AudioQuality?>(
                  value: settings.mobileQuality,
                  onChanged: (q) => settings.mobileQuality = q,
                  items: [
                    const DropdownMenuItem(child: Text('同默认音质')),
                    for (final q in AudioQuality.values)
                      DropdownMenuItem(value: q, child: Text(q.label)),
                  ],
                ),
              ),
              const _NotificationTile(),
            ],
          ),
          const _Section(title: '音频输出', children: [_OutputTiles()]),
          _Section(
            title: '歌词',
            children: [
              ListTile(
                leading: const Icon(Icons.lyrics_outlined),
                title: const Text('歌词来源'),
                subtitle: Text('按顺序获取：${LyricSourcesPage.summary(settings.lyricSources)}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => LyricSourcesPage.open(context),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.translate_rounded),
                title: const Text('显示翻译'),
                value: settings.showTranslation,
                onChanged: (v) => settings.showTranslation = v,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.abc_rounded),
                title: const Text('显示罗马音'),
                value: settings.showRomaji,
                onChanged: (v) => settings.showRomaji = v,
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('屏蔽不雅用语'),
                subtitle: const Text('只对标了不雅用语的歌词生效（AMLL 歌词）'),
                trailing: AppDropdown<ObsceneMask>(
                  value: settings.obsceneMask,
                  items: [
                    for (final m in ObsceneMask.values)
                      DropdownMenuItem(value: m, child: Text(m.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) settings.obsceneMask = v;
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.light_mode_outlined),
                title: const Text('播放页屏幕常亮'),
                subtitle: const Text('暂停时也保持亮屏，离开播放页后恢复系统设置'),
                value: settings.keepScreenOn,
                onChanged: (v) => settings.keepScreenOn = v,
              ),
              const _BackgroundTile(),
              SwitchListTile(
                secondary: const Icon(Icons.history_rounded),
                title: const Text('同步最近播放到网易云'),
                subtitle: const Text('登录后，听过的歌会出现在官方客户端的「最近播放」和听歌排行里'),
                value: settings.syncRecentPlays,
                onChanged: (v) => settings.syncRecentPlays = v,
              ),
            ],
          ),
          _Section(
            title: '高潮显示',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.equalizer_rounded),
                title: const Text('高潮段落显示'),
                subtitle: const Text('优先显示 AMLL 高潮标注，没有标注时分析本地音频和重复歌词'),
                value: settings.showHighlights,
                onChanged: (v) => settings.showHighlights = v,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.title_rounded),
                title: const Text('歌词高潮变色'),
                subtitle: const Text('提前标出高潮歌词和翻译，唱到时再提亮'),
                value: settings.highlightLyrics,
                onChanged: settings.showHighlights ? (v) => settings.highlightLyrics = v : null,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.open_in_new_rounded),
                title: const Text('高潮胶囊'),
                subtitle: const Text('在播放页音质标签旁显示高潮状态与一键跳转胶囊'),
                value: settings.highlightPill,
                onChanged: settings.showHighlights ? (v) => settings.highlightPill = v : null,
              ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('高潮颜色'),
                subtitle: _HighlightSwatches(),
              ),
            ],
          ),
          if (AppScope.of(context).listenCache case final cache?)
            _Section(title: '缓存', children: [_AudioCacheTiles(cache)]),
          _Section(
            title: '关于',
            children: [
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text(AppInfo.name),
                subtitle: const Text('版本 ${AppInfo.version} · 第三方客户端，与网易云音乐官方无关'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => openUrl(AppInfo.repoUrl),
              ),
              if (AppScope.of(context).updates case final updates?)
                ListTile(
                  leading: const Icon(Icons.system_update_rounded),
                  title: const Text('检查更新'),
                  onTap: () => updates.checkManually(context, AppScope.toast),
                ),
              const _LastExitTile(),
            ],
          ),
        ],
      ),
    );
  }
}

class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  static Future<void> open(BuildContext context) =>
      SubPage.push(context, const SubPage(title: '主题设置', body: ThemeSettingsPage()));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppScope.of(context).settings,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final supported = AppScope.dynamicColorSupported(context);
    final ring = context.scheme.onSurface;
    final useDynamic = supported && settings.dynamicColor;

    Widget swatches(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(spacing: 12, runSpacing: 12, children: children),
    );

    return ListView(
      children: [
        _Section(
          title: '界面',
          children: [
            ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: const Text('深浅色'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<AppThemeMode>(
                  segments: [
                    for (final m in AppThemeMode.values)
                      ButtonSegment(value: m, label: Text(m.label)),
                  ],
                  selected: {settings.themeMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => settings.themeMode = v.first,
                ),
              ),
            ),
          ],
        ),
        _Section(
          title: '强调色',
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.album_outlined),
              title: const Text('跟随专辑封面'),
              subtitle: const Text('背景、卡片和播放控件随封面变色，无封面时使用下方配色'),
              value: settings.coverTheme,
              onChanged: (value) => settings.coverTheme = value,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.wallpaper_rounded),
              title: const Text('动态取色'),
              subtitle: Text(supported ? '跟随系统壁纸的颜色' : '需要 Android 12 及以上'),
              value: useDynamic,
              onChanged: supported ? (v) => settings.dynamicColor = v : null,
            ),
            ListTile(
              enabled: !useDynamic,
              leading: const Icon(Icons.palette_outlined),
              title: const Text('主题色'),
              subtitle: swatches([
                for (final (name, color) in AppTheme.seeds)
                  _AccentDot(
                    name: name,
                    color: color,
                    selected: !useDynamic && settings.seedColor == color,
                    enabled: !useDynamic,
                    onTap: () => settings.seedColor = color,
                    ring: ring,
                  ),
                CustomColorButton(
                  initial: settings.seedColor,
                  selected:
                      !useDynamic && !AppTheme.seeds.any((entry) => entry.$2 == settings.seedColor),
                  enabled: !useDynamic,
                  onSelected: (color) => settings.seedColor = color,
                ),
              ]),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _HighlightSwatches extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final selected = settings.highlightColor;
    final palette = PlayerScope.of(context).palette;
    final cover = coverHighlight(context, palette);
    final ring = Theme.of(context).colorScheme.onSurface;
    const colors = [('金色', AppSettings.highlightGold), ...AppTheme.seeds];
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _AccentDot(
            name: '跟随歌曲封面',
            color: cover,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: palette.length > 1 ? palette : [cover, palette.firstOrNull ?? ring],
            ),
            selected: selected == null,
            enabled: true,
            onTap: () => settings.highlightColor = null,
            ring: ring,
          ),
          for (final (name, color) in colors)
            _AccentDot(
              name: name,
              color: color,
              selected: selected == color,
              enabled: true,
              onTap: () => settings.highlightColor = color,
              ring: ring,
            ),
          CustomColorButton(
            initial: selected ?? cover,
            selected: selected != null && !colors.any((entry) => entry.$2 == selected),
            onSelected: (color) => settings.highlightColor = color,
          ),
        ],
      ),
    );
  }
}

class _AccentDot extends StatelessWidget {
  final Gradient? gradient;

  const _AccentDot({
    this.gradient,
    required this.name,
    required this.color,
    required this.selected,
    required this.enabled,
    required this.onTap,
    required this.ring,
  });

  final String name;
  final Color color;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        child: InkResponse(
          onTap: enabled ? onTap : null,
          radius: 26,
          child: Opacity(
            opacity: enabled ? 1 : 0.38,
            child: Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? ring : Colors.transparent, width: 2),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, gradient: gradient, shape: BoxShape.circle),
                child: selected
                    ? Icon(
                        Icons.check_rounded,
                        color: color.computeLuminance() > 0.18 ? Colors.black : Colors.white,
                        size: 20,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationTile extends StatefulWidget {
  const _NotificationTile();

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile> with WidgetsBindingObserver {
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final enabled = await SystemMediaBridge.notificationsEnabled();
    if (mounted && enabled != _enabled) setState(() => _enabled = enabled);
  }

  @override
  Widget build(BuildContext context) {
    if (_enabled) return const SizedBox.shrink();
    return ListTile(
      leading: Icon(Icons.notifications_off_outlined, color: context.colors.accent),
      title: const Text('通知权限未开启'),
      subtitle: const Text('开启后通知栏、控制中心和锁屏才能显示播放控制'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: SystemMediaBridge.openNotificationSettings,
    );
  }
}

/// 听歌缓存：上限、占用、清空。歌曲、图片和数据（歌单、歌词、列表）合在一起算。
class _AudioCacheTiles extends StatefulWidget {
  const _AudioCacheTiles(this.cache);

  final ListenCache cache;

  @override
  State<_AudioCacheTiles> createState() => _AudioCacheTilesState();
}

class _AudioCacheTilesState extends State<_AudioCacheTiles> {
  static const _presets = [1 << 30, 2 << 30, 5 << 30, 10 << 30, 20 << 30];

  ListenCache get cache => widget.cache;

  @override
  void initState() {
    super.initState();
    unawaited(cache.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    return ListenableBuilder(
      listenable: Listenable.merge([cache, ?cache.audio]),
      builder: (context, _) {
        final limit = settings.audioCacheLimit;
        final used = cache.usedBytes;
        return Column(
          children: [
            ListTile(
              leading: const Icon(Icons.sd_storage_outlined),
              title: const Text('听歌缓存上限'),
              subtitle: Text(
                limit <= 0 ? '已关闭：歌曲不保存到本机，歌词和列表照常缓存' : '歌曲、图片、歌词和列表都存在本机，打开更快、少耗流量；超出后先删最久没听的歌',
              ),
              trailing: Text(limit <= 0 ? '关闭' : formatBytes(limit)),
              onTap: () => _pickLimit(context, limit),
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('清空听歌缓存'),
              subtitle: Text(
                '已用 ${formatBytes(used)}（歌曲 ${formatBytes(cache.audioBytes)} · '
                '图片 ${formatBytes(cache.imageBytes)} · 数据 ${formatBytes(cache.dataBytes)}）',
              ),
              enabled: used > 0,
              onTap: () => _confirmClear(context, used),
            ),
          ],
        );
      },
    );
  }

  Future<void> _pickLimit(BuildContext context, int current) async {
    final settings = AppScope.of(context).settings;
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => _OptionsDialog(
        title: '听歌缓存上限',
        children: [
          for (final v in [0, ..._presets])
            _LimitOption(
              label: v == 0
                  ? '关闭'
                  : '${formatBytes(v)}${v == AudioCache.defaultLimit ? '（默认）' : ''}',
              selected: v == current,
              onTap: () => Navigator.pop(context, v),
            ),
          _LimitOption(
            label: _presets.contains(current) || current <= 0
                ? '自定义…'
                : '自定义：${formatBytes(current)}',
            selected: !_presets.contains(current) && current > 0,
            onTap: () async {
              final custom = await _customLimit(context, current);
              if (custom != null && context.mounted) Navigator.pop(context, custom);
            },
          ),
        ],
      ),
    );
    if (picked == null) return;
    settings.audioCacheLimit = picked;
    await cache.refresh();
    await cache.audio?.prune();
  }

  /// 输入以 GB 为单位的上限，允许小数。
  Future<int?> _customLimit(BuildContext context, int current) {
    final controller = TextEditingController(
      text: current > 0 ? (current / (1 << 30)).toStringAsFixed(1) : '',
    );
    int? parse() {
      final gb = double.tryParse(controller.text.trim());
      if (gb == null || gb < 0.1 || gb > 1024) return null;
      return (gb * (1 << 30)).round();
    }

    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AppAlertDialog(
          title: const Text('自定义上限'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixText: 'GB',
              helperText: '0.1 – 1024',
              errorText: controller.text.isEmpty || parse() != null ? null : '请输入 0.1 到 1024',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (parse() case final v?) Navigator.pop(context, v);
            },
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            TextButton(
              onPressed: parse() == null ? null : () => Navigator.pop(context, parse()),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context, int used) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AppAlertDialog(
        title: const Text('清空听歌缓存？'),
        content: Text('将删除 ${formatBytes(used)} 已缓存的歌曲、图片、歌词和列表，之后需要重新下载。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok != true) return;
    await cache.clear();
    AppScope.toast('听歌缓存已清空');
  }
}

class _LimitOption extends StatelessWidget {
  const _LimitOption({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SimpleDialogOption(
      onPressed: onTap,
      child: Row(
        children: [
          Icon(
            selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
            size: 20,
            color: selected ? context.colors.accent : null,
          ),
          const SizedBox(width: 12),
          Text(label),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(AppRadius.panel),
            clipBehavior: Clip.antiAlias,
            child: ListTileTheme(
              data: ListTileTheme.of(context).copyWith(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                minLeadingWidth: 22,
                horizontalTitleGap: 12,
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ),
      ],
    );
  }
}

/// 音频输出：输出通道、位深、采样率、USB DAC 独占。改了立即应用。
class _OutputTiles extends StatelessWidget {
  const _OutputTiles();

  Future<void> _apply(BuildContext context) async {
    final settings = AppScope.of(context).settings;
    final result = await PlayerScope.read(context).applyOutput();
    if (result == null) return;
    if (result.bitDepth != settings.outputBitDepth.bits) {
      AppScope.toast('24 位输出需要 Android 12 及以上，已按 16 位输出');
    } else if (settings.usbExclusive && result.exclusive != ExclusiveState.on) {
      AppScope.toast(result.exclusive.message);
    } else if (!result.deviceFound) {
      AppScope.toast('没找到这个输出设备，先交给系统选择');
    }
  }

  Future<void> _pickDevice(BuildContext context) async {
    final settings = AppScope.of(context).settings;
    final devices = await PlayerScope.read(context).output?.devices() ?? const [];
    if (!context.mounted) return;
    final current = settings.outputDevice;
    final picked = await showAppBottomSheet<(AudioOutputDevice?,)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.auto_mode_rounded),
                title: const Text('系统默认'),
                subtitle: const Text('跟随系统，插拔耳机自动切换'),
                trailing: current == null ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(context).pop((null,)),
              ),
              for (final d in {...devices, ?current})
                ListTile(
                  leading: Icon(_deviceIcon(d.type)),
                  title: Text(d.label),
                  subtitle: devices.contains(d) ? null : const Text('未连接'),
                  trailing: d == current ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(context).pop((d,)),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    settings.outputDevice = picked.$1;
    await _apply(context);
  }

  static IconData _deviceIcon(int type) => switch (type) {
    2 => Icons.speaker_phone_rounded,
    3 || 4 => Icons.headphones_rounded,
    8 || 26 || 27 => Icons.bluetooth_audio_rounded,
    11 || 12 || 22 => Icons.usb_rounded,
    9 || 10 => Icons.tv_rounded,
    _ => Icons.speaker_rounded,
  };

  // 外层的 ListenableBuilder 只重建设置页的列表，这里是 const 子组件，不会跟着重建，
  // 所以自己监听设置，否则开关点了不变，要退出重进才显示。
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppScope.of(context).settings,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final depth = settings.outputBitDepth;
    final fixedRate = depth.followsSourceRate;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.speaker_group_rounded),
          title: const Text('输出通道'),
          subtitle: Text(settings.outputDevice?.label ?? '系统默认'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _pickDevice(context),
        ),
        ListTile(
          leading: const Icon(Icons.graphic_eq_rounded),
          title: const Text('输出位深'),
          subtitle: Text(switch (depth) {
            OutputBitDepth.pcm16 => '高解析音源会降到 16 位',
            OutputBitDepth.pcm24 => '无损和高解析音源按 24 位输出（Android 12+）',
            OutputBitDepth.float32 => '只对 24 位以上的音源生效',
          }),
          trailing: AppDropdown<OutputBitDepth>(
            value: settings.outputBitDepth,
            onChanged: (v) {
              if (v == null) return;
              settings.outputBitDepth = v;
              _apply(context);
            },
            items: [
              for (final v in OutputBitDepth.values)
                DropdownMenuItem(value: v, child: Text(v.label)),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.waves_rounded),
          title: const Text('输出采样率'),
          subtitle: Text(fixedRate ? '${depth.label}输出时跟随音源' : '不跟随音源时由播放器重采样'),
          enabled: !fixedRate,
          trailing: AppDropdown<int>(
            value: fixedRate ? 0 : settings.outputSampleRate,
            onChanged: fixedRate
                ? null
                : (v) {
                    if (v == null) return;
                    settings.outputSampleRate = v;
                    _apply(context);
                  },
            items: [
              for (final r in AudioOutput.sampleRates)
                DropdownMenuItem(value: r, child: Text(AudioOutput.sampleRateLabel(r))),
            ],
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.usb_rounded),
          title: const Text('USB DAC 独占模式'),
          subtitle: const Text('绕过系统混音直通 DAC（bit-perfect）。需要 Android 14+，其他应用的声音会被静音'),
          value: settings.usbExclusive,
          onChanged: (v) {
            settings.usbExclusive = v;
            _apply(context);
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.queue_music_rounded),
          title: const Text('与其他应用同时播放'),
          subtitle: const Text('其他应用出声时不暂停，也不打断其他应用。拔耳机不会自动暂停'),
          value: settings.mixWithOthers,
          onChanged: (v) => PlayerScope.read(context).setMixWithOthers(v),
        ),
      ],
    );
  }
}

class _OptionsDialog extends StatelessWidget {
  const _OptionsDialog({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(title: Text(title), children: children);
  }
}

/// 上次异常退出的系统记录，点按复制，方便反馈后台被结束或崩溃的问题。没有记录时不显示。
class _LastExitTile extends StatefulWidget {
  const _LastExitTile();

  @override
  State<_LastExitTile> createState() => _LastExitTileState();
}

class _LastExitTileState extends State<_LastExitTile> {
  late final _exit = SystemMediaBridge.lastExit();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _exit,
    builder: (context, snapshot) {
      final exit = snapshot.data;
      if (exit == null) return const SizedBox.shrink();
      return ListTile(
        leading: const Icon(Icons.bug_report_outlined),
        title: const Text('上次异常退出'),
        subtitle: Text(exit.split('\n').first),
        trailing: const Icon(Icons.copy_rounded, size: 18),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: exit));
          AppScope.toast('已复制退出记录');
        },
      );
    },
  );
}

/// 后台运行：没允许时点按弹系统对话框，已允许时打开应用详情，方便再开自启动。非 Android 不显示。
class _BackgroundTile extends StatefulWidget {
  const _BackgroundTile();

  @override
  State<_BackgroundTile> createState() => _BackgroundTileState();
}

class _BackgroundTileState extends State<_BackgroundTile> {
  late final AppLifecycleListener _lifecycle;
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  Future<void> _check() async {
    final allowed = await SystemMediaBridge.backgroundAllowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allowed = _allowed;
    if (allowed == null || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    return ListTile(
      leading: const Icon(Icons.battery_saver_rounded),
      title: const Text('后台运行'),
      subtitle: Text(allowed ? '已允许。仍被结束时，点这里打开系统设置，开启「自启动」并取消耗电限制' : '未允许，熄屏或切到后台后可能被系统结束。点按允许'),
      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
      onTap: allowed ? SystemMediaBridge.openAppSettings : SystemMediaBridge.requestBackground,
    );
  }
}
