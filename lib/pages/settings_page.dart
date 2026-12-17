import 'dart:async';

import 'package:flutter/material.dart';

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
import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/share.dart';
import 'export_page.dart';
import 'login_page.dart';
import 'lyric_sources_page.dart';
import 'music/nav.dart';
import '../widgets/miuix_symbols.dart';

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
                  leading: const AppIcon(Icons.person_rounded),
                  title: Text(p.nickname),
                  subtitle: Text('UID ${p.userId}${p.vipType > 0 ? ' · 会员' : ''}'),
                  trailing: TextButton(
                    onPressed: account.busy ? null : account.logout,
                    child: const Text('退出登录'),
                  ),
                ),
              if (account.isLoggedIn) ...[
                ListTile(
                  leading: const AppIcon(Icons.playlist_play_rounded),
                  title: const Text('导出歌曲列表'),
                  subtitle: const Text('把喜欢的音乐、歌单、听歌记录存成 txt，方便导入其他平台'),
                  trailing: const AppIcon(Icons.chevron_right_rounded),
                  onTap: () => ExportPage.open(context),
                ),
                ListTile(
                  leading: const AppIcon(Icons.cookie_outlined),
                  title: const Text('导出 Cookie'),
                  subtitle: const Text('复制当前登录的 Cookie，请勿泄露给他人'),
                  onTap: () => exportCookie(context),
                ),
              ] else
                ListTile(
                  leading: const AppIcon(Icons.login_rounded),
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
                leading: const AppIcon(Icons.palette_outlined),
                title: const Text('主题设置'),
                subtitle: Text('${settings.uiStyle.label} · ${settings.themeMode.label}'),
                trailing: const AppIcon(Icons.chevron_right_rounded),
                onTap: () => ThemeSettingsPage.open(context),
              ),
            ],
          ),
          _Section(
            title: '播放',
            children: [
              ListTile(
                leading: const AppIcon(Icons.high_quality_rounded),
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
                leading: const AppIcon(Icons.signal_cellular_alt_rounded),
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
                leading: const AppIcon(Icons.lyrics_outlined),
                title: const Text('歌词来源'),
                subtitle: Text('按顺序获取：${LyricSourcesPage.summary(settings.lyricSources)}'),
                trailing: const AppIcon(Icons.chevron_right_rounded),
                onTap: () => LyricSourcesPage.open(context),
              ),
              SwitchListTile(
                secondary: const AppIcon(Icons.translate_rounded),
                title: const Text('显示翻译'),
                value: settings.showTranslation,
                onChanged: (v) => settings.showTranslation = v,
              ),
              SwitchListTile(
                secondary: const AppIcon(Icons.abc_rounded),
                title: const Text('显示罗马音'),
                value: settings.showRomaji,
                onChanged: (v) => settings.showRomaji = v,
              ),
              ListTile(
                leading: const AppIcon(Icons.visibility_off_outlined),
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
                secondary: const AppIcon(Icons.history_rounded),
                title: const Text('同步最近播放到网易云'),
                subtitle: const Text('登录后，听过的歌会出现在官方客户端的「最近播放」和听歌排行里'),
                value: settings.syncRecentPlays,
                onChanged: (v) => settings.syncRecentPlays = v,
              ),
            ],
          ),
          if (AppScope.of(context).listenCache case final cache?)
            _Section(title: '缓存', children: [_AudioCacheTiles(cache)]),
          _Section(
            title: '关于',
            children: [
              ListTile(
                leading: const AppIcon(Icons.info_outline_rounded),
                title: const Text(AppInfo.name),
                subtitle: const Text('版本 ${AppInfo.version} · 第三方客户端，与网易云音乐官方无关'),
                trailing: const AppIcon(Icons.open_in_new_rounded, size: 18),
                onTap: () => openUrl(AppInfo.repoUrl),
              ),
              if (AppScope.of(context).updates case final updates?)
                ListTile(
                  leading: const AppIcon(Icons.system_update_rounded),
                  title: const Text('检查更新'),
                  onTap: () => updates.checkManually(context, AppScope.toast),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 主题设置：切换 Miuix / Material 3，两种风格各有一组自己的设置，互不影响。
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
    final miuix = settings.uiStyle == UiStyle.miuix;
    String current(UiStyle u) => settings.uiStyle == u ? '（使用中）' : '';

    // Miuix：强调色、跟随壁纸、底栏毛玻璃、侧滑翻页。
    final miuixDynamic = supported && settings.miuixDynamicColor;
    // Material 3：动态取色、主题色。
    final md3Dynamic = supported && settings.dynamicColor;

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
              leading: const AppIcon(Icons.style_outlined),
              title: const Text('界面风格'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<UiStyle>(
                  segments: [
                    for (final u in UiStyle.values) ButtonSegment(value: u, label: Text(u.label)),
                  ],
                  selected: {settings.uiStyle},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => settings.uiStyle = v.first,
                ),
              ),
            ),
            ListTile(
              leading: const AppIcon(Icons.dark_mode_outlined),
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
        // 正在用的风格排在前面。
        for (final style in miuix ? UiStyle.values : UiStyle.values.reversed)
          if (style == UiStyle.miuix)
            _Section(
              title: 'Miuix${current(UiStyle.miuix)}',
              children: [
                ListTile(
                  enabled: !miuixDynamic,
                  leading: const AppIcon(Icons.color_lens_outlined),
                  title: const Text('强调色'),
                  subtitle: swatches([
                    for (final (name, color) in MiuixTheme.accents)
                      _AccentDot(
                        name: name,
                        color: color,
                        selected: !miuixDynamic && settings.miuixAccent == color,
                        enabled: !miuixDynamic,
                        onTap: () => settings.miuixAccent = color,
                        ring: ring,
                      ),
                    _CustomColorDot(
                      color: settings.miuixAccent,
                      selected:
                          !miuixDynamic && !MiuixTheme.accents.any((e) => e.$2 == settings.miuixAccent),
                      enabled: !miuixDynamic,
                      ring: ring,
                      onTap: () async {
                        final picked = await _pickCustomColor(
                          context,
                          title: '自定义强调色',
                          initial: settings.miuixAccent,
                        );
                        if (picked != null) settings.miuixAccent = picked;
                      },
                    ),
                  ]),
                ),
                SwitchListTile(
                  secondary: const AppIcon(Icons.wallpaper_rounded),
                  title: const Text('强调色跟随壁纸'),
                  subtitle: Text(supported ? '用系统壁纸的主色代替上面选的颜色' : '需要 Android 12 及以上'),
                  value: miuixDynamic,
                  onChanged: supported ? (v) => settings.miuixDynamicColor = v : null,
                ),
                SwitchListTile(
                  secondary: const AppIcon(Icons.blur_on_rounded),
                  title: const Text('底栏毛玻璃'),
                  subtitle: const Text('底栏半透明，模糊后面的内容；关掉是不透明底色'),
                  value: settings.miuixBlurNav,
                  onChanged: (v) => settings.miuixBlurNav = v,
                ),
                SwitchListTile(
                  secondary: const AppIcon(Icons.swipe_right_alt_rounded),
                  title: const Text('侧滑翻页'),
                  subtitle: const Text('新页面从右侧推入，可从左边缘滑回；关掉用淡入转场'),
                  value: settings.miuixSlideTransition,
                  onChanged: (v) => settings.miuixSlideTransition = v,
                ),
              ],
            )
          else
            _Section(
              title: 'Material 3${current(UiStyle.md3)}',
              children: [
                SwitchListTile(
                  secondary: const AppIcon(Icons.wallpaper_rounded),
                  title: const Text('动态取色'),
                  subtitle: Text(supported ? '跟随系统壁纸的颜色' : '需要 Android 12 及以上'),
                  value: md3Dynamic,
                  onChanged: supported ? (v) => settings.dynamicColor = v : null,
                ),
                ListTile(
                  enabled: !md3Dynamic,
                  leading: const AppIcon(Icons.palette_outlined),
                  title: const Text('主题色'),
                  subtitle: swatches([
                    for (final (name, color) in AppTheme.seeds)
                      _SeedSwatch(
                        name: name,
                        color: color,
                        selected: !md3Dynamic && settings.seedColor == color,
                        enabled: !md3Dynamic,
                        onTap: () => settings.seedColor = color,
                        ring: ring,
                      ),
                    _CustomColorDot(
                      color: settings.seedColor,
                      selected: !md3Dynamic && !AppTheme.seeds.any((e) => e.$2 == settings.seedColor),
                      enabled: !md3Dynamic,
                      ring: ring,
                      onTap: () async {
                        final picked = await _pickCustomColor(
                          context,
                          title: '自定义主题色',
                          initial: settings.seedColor,
                        );
                        if (picked != null) settings.seedColor = picked;
                      },
                    ),
                  ]),
                ),
              ],
            ),
        _Section(
          title: '高潮显示',
          children: [
            SwitchListTile(
              secondary: const AppIcon(Icons.graphic_eq_rounded),
              title: const Text('高潮段落显示'),
              subtitle: ListenableBuilder(
                listenable: AppScope.of(context).player,
                builder: (context, _) {
                  final status = settings.showChorusHighlight ? AppScope.of(context).player.chorusStatus : null;
                  return Text(status == null
                    ? '优先使用 AMLL 标注，其次结合音频和歌词判断，证据不足时仅分析音频'
                    : '当前歌曲 · $status');
                },
              ),
              value: settings.showChorusHighlight,
              onChanged: (v) => settings.showChorusHighlight = v,
            ),
            SwitchListTile(
              secondary: const AppIcon(Icons.text_fields_rounded),
              title: const Text('歌词高潮变色'),
              subtitle: const Text('歌词页中的高潮段落同步使用高潮颜色高亮显示'),
              value: settings.showChorusHighlight && settings.showChorusLyrics,
              onChanged: settings.showChorusHighlight
                  ? (v) => settings.showChorusLyrics = v
                  : null,
            ),
            SwitchListTile(
              secondary: const AppIcon(Icons.open_in_new_rounded),
              title: const Text('高潮胶囊'),
              subtitle: const Text('在播放页音质标签旁显示高潮状态与一键跳转胶囊'),
              value: settings.showChorusHighlight && settings.showChorusPill,
              onChanged: settings.showChorusHighlight
                  ? (v) => settings.showChorusPill = v
                  : null,
            ),
            ListTile(
              enabled: settings.showChorusHighlight,
              leading: const AppIcon(Icons.color_lens_outlined),
              title: const Text('高潮颜色'),
              subtitle: swatches([
                _AutoChorusDot(
                  selected: settings.chorusColor == null,
                  enabled: settings.showChorusHighlight,
                  onTap: () => settings.chorusColor = null,
                  ring: ring,
                ),
                for (final (name, color) in ChorusPalette.presets)
                  _AccentDot(
                    name: name,
                    color: color,
                    selected: settings.chorusColor == color,
                    enabled: settings.showChorusHighlight,
                    onTap: () => settings.chorusColor = color,
                    ring: ring,
                  ),
                _CustomColorDot(
                  color: settings.chorusColor ?? ChorusPalette.gold,
                  selected:
                      settings.chorusColor != null &&
                      !ChorusPalette.presets.any((e) => e.$2 == settings.chorusColor),
                  enabled: settings.showChorusHighlight,
                  ring: ring,
                  onTap: () async {
                    final picked = await _pickCustomColor(
                      context,
                      title: '自定义高潮颜色',
                      initial: settings.chorusColor ?? ChorusPalette.gold,
                    );
                    if (picked != null) settings.chorusColor = picked;
                  },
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

Future<Color?> _pickCustomColor(
  BuildContext context, {
  required String title,
  required Color initial,
}) => showDialog<Color>(
  context: context,
  builder: (_) => _CustomColorDialog(title: title, initial: initial),
);

/// 自定义颜色圆点：未选中自定义色时显示彩色色轮；已选中自定义色时直接显示该颜色并打勾。
class _CustomColorDot extends StatelessWidget {
  const _CustomColorDot({
    required this.color,
    required this.selected,
    required this.enabled,
    required this.onTap,
    required this.ring,
  });

  final Color color;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    const label = '自定义颜色';
    final checkColor = color.computeLuminance() > 0.65 ? Colors.black87 : Colors.white;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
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
              child: selected
                  ? DecoratedBox(
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      child: AppIcon(Icons.check_rounded, color: checkColor, size: 20),
                    )
                  : DecoratedBox(
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          colors: [
                            Color(0xFFFF3B30),
                            Color(0xFFFFCC00),
                            Color(0xFF34C759),
                            Color(0xFF00C7BE),
                            Color(0xFF007AFF),
                            Color(0xFFAF52DE),
                            Color(0xFFFF2D55),
                            Color(0xFFFF3B30),
                          ],
                        ),
                      ),
                      child: Center(
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            shape: BoxShape.circle,
                          ),
                          child: AppIcon(
                            Icons.colorize_rounded,
                            size: 14,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// HSV 2D 色板 + 色相条 + Hex 输入框的自定义取色对话框。
class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({required this.title, required this.initial});

  final String title;
  final Color initial;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hexController = TextEditingController(
    text: _formatHex(widget.initial),
  );
  bool _hexValid = true;

  static String _formatHex(Color c) =>
      (c.toARGB32() & 0x00FFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0');

  static Color? _parseHex(String raw) {
    final clean = raw.trim().replaceFirst('#', '');
    if (clean.length != 6) return null;
    final rgb = int.tryParse(clean, radix: 16);
    if (rgb == null) return null;
    return Color(0xFF000000 | rgb);
  }

  void _updateHsv(HSVColor next) {
    final c = next.toColor();
    setState(() {
      _hsv = next;
      _hexValid = true;
      final formatted = _formatHex(c);
      if (_hexController.text.toUpperCase() != formatted) {
        _hexController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }
    });
  }

  void _onHexChanged(String text) {
    final parsed = _parseHex(text);
    if (parsed != null) {
      setState(() {
        _hsv = HSVColor.fromColor(parsed);
        _hexValid = true;
      });
    } else {
      setState(() => _hexValid = false);
    }
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _hsv.toColor();
    final pureHue = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();

    return AppAlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
              // 2D 饱和度 / 明度取色面板。
              LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  const h = 164.0;
                  void pickAt(Offset pos) {
                    final s = (pos.dx / w).clamp(0.0, 1.0);
                    final v = 1.0 - (pos.dy / h).clamp(0.0, 1.0);
                    _updateHsv(_hsv.withSaturation(s).withValue(v));
                  }

                  return GestureDetector(
                    onPanDown: (d) => pickAt(d.localPosition),
                    onPanUpdate: (d) => pickAt(d.localPosition),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: w,
                        height: h,
                        child: Stack(
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(colors: [Colors.white, pureHue]),
                              ),
                              child: const SizedBox.expand(),
                            ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.transparent, Colors.black],
                                ),
                              ),
                              child: SizedBox.expand(),
                            ),
                            Positioned(
                              left: (_hsv.saturation * w - 11).clamp(0.0, w - 22),
                              top: ((1 - _hsv.value) * h - 11).clamp(0.0, h - 22),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: current,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 2.5),
                                  boxShadow: const [
                                    BoxShadow(color: Color(0x55000000), blurRadius: 4),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              // 彩虹色相滑条。
              LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  const h = 24.0;
                  void pickHue(Offset pos) {
                    final hue = (pos.dx / w).clamp(0.0, 1.0) * 360.0;
                    _updateHsv(_hsv.withHue(hue >= 360 ? 359.9 : hue));
                  }

                  return GestureDetector(
                    onPanDown: (d) => pickHue(d.localPosition),
                    onPanUpdate: (d) => pickHue(d.localPosition),
                    child: SizedBox(
                      width: w,
                      height: h,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 14,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(7),
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFFFF0000),
                                  Color(0xFFFFFF00),
                                  Color(0xFF00FF00),
                                  Color(0xFF00FFFF),
                                  Color(0xFF0000FF),
                                  Color(0xFFFF00FF),
                                  Color(0xFFFF0000),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: ((_hsv.hue / 360.0) * w - 12).clamp(0.0, w - 24),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: pureHue,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2.5),
                                boxShadow: const [
                                  BoxShadow(color: Color(0x44000000), blurRadius: 4),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              // 实时预览 + 十六进制色值输入。
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: current,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _hexController,
                      maxLength: 7,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        prefixText: '#',
                        counterText: '',
                        labelText: '十六进制色值',
                        errorText: _hexValid ? null : '请输入 6 位十六进制色值',
                        isDense: true,
                      ),
                      onChanged: _onHexChanged,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _hexValid ? () => Navigator.of(context).pop(current) : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 高潮颜色里的「自动对比色」圆点：金紫双色渐变圆环，自动避开当前主色色相。
class _AutoChorusDot extends StatelessWidget {
  const _AutoChorusDot({
    required this.selected,
    required this.enabled,
    required this.onTap,
    required this.ring,
  });

  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    const label = '自动对比色';
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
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
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [ChorusPalette.gold, ChorusPalette.violet],
                  ),
                ),
                child: Center(
                  child: selected
                      ? const AppIcon(Icons.check_rounded, color: Colors.white, size: 20)
                      : const Text(
                          '自动',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Miuix 强调色的圆点：纯色，选中时外圈描边、中间一个对勾。
class _AccentDot extends StatelessWidget {
  const _AccentDot({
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
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: selected
                    ? const AppIcon(Icons.check_rounded, color: Colors.white, size: 20)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一个主题色圆点：上半是种子色生成的 primary，下半是 tertiary，和系统壁纸取色的样式一致。
class _SeedSwatch extends StatelessWidget {
  const _SeedSwatch({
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
    final s = ColorScheme.fromSeed(seedColor: color, brightness: Theme.of(context).brightness);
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
              child: ClipOval(
                child: Column(
                  children: [
                    Expanded(
                      child: ColoredBox(color: s.primary, child: const SizedBox.expand()),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: ColoredBox(
                              color: s.secondaryContainer,
                              child: const SizedBox.expand(),
                            ),
                          ),
                          Expanded(
                            child: ColoredBox(color: s.tertiary, child: const SizedBox.expand()),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 通知关着时提示去打开：后台播放的媒体通知、控制中心和锁屏卡片都依赖它。
/// 从系统设置回来时重新检查。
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
      leading: AppIcon(Icons.notifications_off_outlined, color: context.colors.accent),
      title: const Text('通知权限未开启'),
      subtitle: const Text('开启后通知栏、控制中心和锁屏才能显示播放控制'),
      trailing: const AppIcon(Icons.chevron_right_rounded),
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
              leading: const AppIcon(Icons.sd_storage_outlined),
              title: const Text('听歌缓存上限'),
              subtitle: Text(
                limit <= 0 ? '已关闭：歌曲不保存到本机，歌词和列表照常缓存' : '歌曲、图片、歌词和列表都存在本机，打开更快、少耗流量；超出后先删最久没听的歌',
              ),
              trailing: Text(limit <= 0 ? '关闭' : formatBytes(limit)),
              onTap: () => _pickLimit(context, limit),
            ),
            ListTile(
              leading: const AppIcon(Icons.delete_sweep_outlined),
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
    // Miuix：选中项文字变蓝，右边一个对勾；Material 3：左边单选圆点。
    if (context.miuix != null) {
      final accent = context.colors.accent;
      return SimpleDialogOption(
        onPressed: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 16,
                  color: selected ? accent : null,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (selected) AppIcon(Icons.check_rounded, size: 20, color: accent),
          ],
        ),
      );
    }
    return SimpleDialogOption(
      onPressed: onTap,
      child: Row(
        children: [
          AppIcon(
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
    // Miuix 的分组小标题（SmallTitle）：14sp 粗体灰蓝色，左边和卡片内文字对齐。
    if (context.miuix case final m?) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 16, 28, 8),
        child: Text(
          title,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: m.smallTitle),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        title,
        style: TextStyle(color: context.colors.accent, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// 设置的一组：小标题 + 若干行。Miuix 风格下这些行放进一张白色圆角卡片。
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final miuix = context.miuix;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title),
        if (miuix == null)
          ...children
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Card(
              color: miuix.card,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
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
                leading: const AppIcon(Icons.auto_mode_rounded),
                title: const Text('系统默认'),
                subtitle: const Text('跟随系统，插拔耳机自动切换'),
                trailing: current == null ? const AppIcon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(context).pop((null,)),
              ),
              for (final d in {...devices, ?current})
                ListTile(
                  leading: AppIcon(_deviceIcon(d.type)),
                  title: Text(d.label),
                  subtitle: devices.contains(d) ? null : const Text('未连接'),
                  trailing: d == current ? const AppIcon(Icons.check_rounded) : null,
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
          leading: const AppIcon(Icons.speaker_group_rounded),
          title: const Text('输出通道'),
          subtitle: Text(settings.outputDevice?.label ?? '系统默认'),
          trailing: const AppIcon(Icons.chevron_right_rounded),
          onTap: () => _pickDevice(context),
        ),
        ListTile(
          leading: const AppIcon(Icons.graphic_eq_rounded),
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
          leading: const AppIcon(Icons.waves_rounded),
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
          secondary: const AppIcon(Icons.usb_rounded),
          title: const Text('USB DAC 独占模式'),
          subtitle: const Text('绕过系统混音直通 DAC（bit-perfect）。需要 Android 14+，其他应用的声音会被静音'),
          value: settings.usbExclusive,
          onChanged: (v) {
            settings.usbExclusive = v;
            _apply(context);
          },
        ),
        SwitchListTile(
          secondary: const AppIcon(Icons.queue_music_rounded),
          title: const Text('与其他应用同时播放'),
          subtitle: const Text('其他应用出声时不暂停，也不打断其他应用。拔耳机不会自动暂停'),
          value: settings.mixWithOthers,
          onChanged: (v) => PlayerScope.read(context).setMixWithOthers(v),
        ),
      ],
    );
  }
}

/// 单选列表对话框：Material 3 下是 [SimpleDialog]；Miuix 下是玻璃对话框，标题居中。
class _OptionsDialog extends StatelessWidget {
  const _OptionsDialog({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (context.miuix == null) {
      return SimpleDialog(title: Text(title), children: children);
    }
    final theme = Theme.of(context);
    return GlassDialog(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 24, 0, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: theme.dialogTheme.titleTextStyle ?? theme.textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: SingleChildScrollView(child: Column(children: children)),
            ),
          ],
        ),
      ),
    );
  }
}
