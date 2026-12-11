import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/cookies.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../data/song_export.dart';
import '../state/account_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/share.dart';
import '../widgets/app_dialog.dart';
import '../widgets/miuix_symbols.dart';

/// 一项可导出的歌曲列表：歌单或听歌记录。
class _Source {
  const _Source(this.key, this.title, this.subtitle, this.fileName, this.load);

  final String key;
  final String title;
  final String subtitle;
  final String fileName;
  final Future<List<Song>> Function() load;
}

/// 导出歌曲列表：把「我喜欢的音乐」、歌单、听歌记录存成 txt，每行「歌曲名 歌手1/歌手2」，
/// 方便导入其他音乐平台。每个列表一个文件，存到下载目录的 X-Music 文件夹。
class ExportPage extends StatefulWidget {
  const ExportPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ExportPage()));

  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  final _selected = <String>{};
  String? _progress;

  bool get _busy => _progress != null;

  static String _date() {
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}';
  }

  List<(String, List<_Source>)> _groups(BuildContext context) {
    final account = AccountScope.of(context);
    final api = AppScope.of(context).api;
    final uid = account.profile?.userId;
    final date = _date();
    _Source playlist(Playlist p) => _Source(
      'playlist_${p.id}',
      p.isLikedList ? '我喜欢的音乐' : p.name,
      '${p.trackCount} 首',
      exportFileName('${p.isLikedList ? '我喜欢的音乐' : p.name}_$date'),
      () async => (await api.playlistDetail(p.id)).tracks,
    );
    final liked = account.likedPlaylist;
    final own = account.ownPlaylists;
    final others = [
      for (final p in account.playlists)
        if (!p.isLikedList && p.creatorId != uid) p,
    ];
    return [
      if (liked != null) ('我喜欢的音乐', [playlist(liked)]),
      if (own.isNotEmpty) ('创建的歌单', [for (final p in own) playlist(p)]),
      if (others.isNotEmpty) ('收藏的歌单', [for (final p in others) playlist(p)]),
      if (uid != null)
        (
          '听歌记录',
          [
            _Source(
              'recent',
              '最近播放',
              '最近听过的歌，最多 300 首',
              exportFileName('最近播放_$date'),
              () => api.recentSongs(),
            ),
            _Source(
              'rank_all',
              '听歌排行 · 所有时间',
              '按播放次数排序',
              exportFileName('听歌排行_所有时间_$date'),
              () async => [for (final r in await api.playRecord(uid, weekly: false)) r.song],
            ),
            _Source(
              'rank_week',
              '听歌排行 · 最近一周',
              '按播放次数排序',
              exportFileName('听歌排行_最近一周_$date'),
              () async => [for (final r in await api.playRecord(uid)) r.song],
            ),
          ],
        ),
    ];
  }

  Future<void> _export(List<_Source> sources) async {
    final saved = <String>[];
    final failed = <String>[];
    for (final (i, s) in sources.indexed) {
      setState(() => _progress = '正在导出 ${i + 1}/${sources.length}：${s.title}');
      try {
        final songs = await s.load();
        if (songs.isEmpty) {
          failed.add('${s.title}：没有歌曲');
          continue;
        }
        final where = await saveTextFile(s.fileName, songExportText(songs));
        if (where == null) {
          // Android 9 及以下刚弹了存储权限申请。
          failed.add('${s.title}：需要存储权限，授权后再导出一次');
          break;
        }
        saved.add(where);
      } catch (e) {
        failed.add('${s.title}：$e');
      }
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() => _progress = null);
    await showDialog<void>(
      context: context,
      builder: (context) => AppAlertDialog(
        icon: AppIcon(saved.isEmpty ? Icons.error_outline_rounded : Icons.task_alt_rounded),
        title: Text(saved.isEmpty ? '导出失败' : '已导出 ${saved.length} 个文件'),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              if (saved.isNotEmpty) '保存位置：\n${saved.join('\n')}',
              if (failed.isNotEmpty) '未导出：\n${failed.join('\n')}',
            ].join('\n\n'),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('好'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = AccountScope.of(context);
    final colors = context.colors;
    final groups = account.isLoggedIn ? _groups(context) : const <(String, List<_Source>)>[];
    final all = [for (final (_, items) in groups) ...items];
    final chosen = [
      for (final s in all)
        if (_selected.contains(s.key)) s,
    ];
    final allChosen = all.isNotEmpty && chosen.length == all.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('导出歌曲列表'),
        actions: [
          if (all.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      allChosen
                          ? _selected.clear()
                          : _selected.addAll([for (final s in all) s.key]);
                    }),
              child: Text(allChosen ? '全不选' : '全选'),
            ),
        ],
      ),
      body: !account.isLoggedIn
          ? const Center(child: Text('登录后才能导出'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    '每个列表存成一个 txt 文件，每行一首：「歌曲名 歌手1/歌手2」，'
                    '大部分音乐平台的「导入外部歌单」都能识别。文件保存在下载目录的 X-Music 文件夹。',
                    style: TextStyle(color: colors.textSecondary, height: 1.4),
                  ),
                ),
                for (final (title, items) in groups)
                  if (items.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                      child: Text(
                        title,
                        style: TextStyle(color: colors.accent, fontWeight: FontWeight.w700),
                      ),
                    ),
                    for (final s in items)
                      CheckboxListTile(
                        value: _selected.contains(s.key),
                        title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(s.subtitle),
                        onChanged: _busy
                            ? null
                            : (v) => setState(
                                () => v == true ? _selected.add(s.key) : _selected.remove(s.key),
                              ),
                      ),
                  ],
              ],
            ),
      bottomNavigationBar: !account.isLoggedIn
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_progress case final p?) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(p, style: TextStyle(color: colors.textSecondary)),
                    const SizedBox(height: 8),
                  ],
                  FilledButton.icon(
                    onPressed: _busy || chosen.isEmpty ? null : () => _export(chosen),
                    icon: const AppIcon(Icons.file_download_outlined),
                    label: Text(chosen.isEmpty ? '选择要导出的列表' : '导出 ${chosen.length} 个列表'),
                  ),
                ],
              ),
            ),
    );
  }
}

/// 导出 Cookie：先提醒不要泄露，确认后复制到剪贴板。
Future<void> exportCookie(BuildContext context) async {
  final cookie = encodeCookie(AppScope.of(context).api.cookies);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AppAlertDialog(
      icon: const AppIcon(Icons.warning_amber_rounded),
      title: const Text('导出 Cookie'),
      content: const Text(
        'Cookie 就是你的登录凭证，拿到它的人不需要密码就能登录并操作你的网易云账号。\n\n'
        '请不要随意发给他人，也不要粘贴到不信任的网站或应用。\n\n'
        '注意：本应用的「退出登录」只会清除本机保存的 Cookie，服务端不会让它失效。'
        '如需注销 Cookie，请在网易云官方 App 的「账号与安全 → 登录设备管理」里移除对应设备。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('复制')),
      ],
    ),
  );
  if (ok != true) return;
  await Clipboard.setData(ClipboardData(text: cookie));
  AppScope.toast('已复制 Cookie，请妥善保管');
}
