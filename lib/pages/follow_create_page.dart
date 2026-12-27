import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app.dart';
import '../data/listen_room.dart';
import '../state/account_controller.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';
import 'music/nav.dart';

/// 创建主理人房（实验）。参数格式来自官方 Android 9.6.05 的静态分析，普通账号能不能创建没有确认，
/// 所以类型和歌单都可以改，服务端返回什么就显示什么。
class FollowCreatePage extends StatefulWidget {
  const FollowCreatePage({super.key});

  static Future<void> open(BuildContext context) => SubPage.push(context, const FollowCreatePage());

  @override
  State<FollowCreatePage> createState() => _FollowCreatePageState();
}

class _FollowCreatePageState extends State<FollowCreatePage> {
  static const _types = ['NORMAL', 'ARTIST'];

  /// 开房时最多带这么多首，官方上限是 1000。
  static const _songLimit = 200;

  final _title = TextEditingController();
  final _type = TextEditingController(text: _types.first);
  final _playlist = TextEditingController();
  List<String> _songs = const [];
  bool _started = false;
  bool _busy = false;
  String? _result;

  /// 创建成功的房间号和入房编号，关闭房间时要用。
  ({String id, String session})? _room;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final player = PlayerScope.read(context);
    _songs = [
      for (final s in player.queue.skip(player.index < 0 ? 0 : player.index).take(_songLimit)) s.id,
    ];
    _title.text = '${AccountScope.of(context).profile?.nickname ?? '我'}的房间';
    _playlist.text = _formats.first.$2;
  }

  @override
  void dispose() {
    _title.dispose();
    _type.dispose();
    _playlist.dispose();
    super.dispose();
  }

  /// 官方的 `FLTCreateRoomPlayListInfo`。从播放队列创建时没有歌单，不确定官方是不带
  /// `playlistId` 还是填 0，所以两种都给。
  List<(String, String)> get _formats {
    final ids = [for (final id in _songs) ?int.tryParse(id)];
    final info = {
      'mode': 'ORDER_LOOP',
      'originSongIds': ids,
      'playSongIds': ids,
      'playingSongId': ?ids.firstOrNull,
    };
    return [
      ('官方格式', jsonEncode(info)),
      ('官方格式，歌单填 0', jsonEncode({...info, 'playlistId': 0})),
    ];
  }

  Future<void> _create() async {
    FocusScope.of(context).unfocus();
    final api = AppScope.of(context).api;
    final type = _type.text.trim();
    setState(() {
      _busy = true;
      _result = null;
    });
    String result;
    ({String id, String session})? room;
    try {
      final data = await api.createFollow(_title.text.trim(), type, _playlist.text.trim());
      final info = decodeRoomMap(data['roomInfo']);
      final id = '${info['roomId'] ?? data['roomId'] ?? ''}';
      if (id.isNotEmpty) room = (id: id, session: MultiRoom.follow(data).session);
      result = describeRoomData(data);
    } catch (e) {
      result = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _room = room;
      _result = result;
    });
  }

  Future<void> _close() async {
    final room = _room;
    if (room == null) return;
    setState(() => _busy = true);
    try {
      await AppScope.of(context).api.exitFollow(room.id, room.session, 0);
      if (mounted) setState(() => _room = null);
      AppScope.toast('已退出刚创建的房间');
    } catch (e) {
      AppScope.toast('退出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    AppScope.toast('已复制');
  }

  String _link(String id) =>
      Uri.https('st.music.163.com', '/listen-together/multishare/index.html', {
        'roomId': id,
        'inviterUid': '${AccountScope.of(context).profile?.userId ?? 0}',
        'isFLT': 'true',
        'roomType': 'normal',
      }).toString();

  Widget _choices(List<(String, String)> options, TextEditingController field) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 16),
    child: Wrap(
      spacing: 8,
      children: [
        for (final (label, value) in options)
          ChoiceChip(
            label: Text(label),
            selected: field.text == value,
            onSelected: _busy ? null : (_) => setState(() => field.text = value),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final room = _room;
    return SubPage(
      title: '创建主理人房',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          Text(
            '实验功能。官方没有公开这个接口的用法，账号不一定有权限。创建成功的话是一个真实的房间，别人可能看得到。',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: '房间标题', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _type,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '房间类型 roomType',
              border: OutlineInputBorder(),
            ),
          ),
          _choices([for (final t in _types) (t, t)], _type),
          TextField(
            controller: _playlist,
            onChanged: (_) => setState(() {}),
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: '开房歌单 initPlaylist',
              helperText: _songs.isEmpty
                  ? '先播放一个歌单，会自动填上歌曲'
                  : '取自当前播放列表，从正在放的歌开始 ${_songs.length} 首',
              border: const OutlineInputBorder(),
            ),
          ),
          _choices(_formats, _playlist),
          FilledButton(
            onPressed: _busy || room != null || _songs.isEmpty ? null : _create,
            child: Text(_busy ? '请稍候…' : '创建'),
          ),
          if (_result case final result?) ...[
            const SizedBox(height: 20),
            Text(room == null ? '服务端返回' : '房间已创建', style: text.titleMedium),
            const SizedBox(height: 8),
            SelectableText(result, style: text.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => _copy(
                    'roomType=${_type.text.trim()}\ninitPlaylist=${_playlist.text.trim()}\n$result',
                  ),
                  child: const Text('复制结果'),
                ),
                if (room != null) ...[
                  TextButton(onPressed: () => _copy(_link(room.id)), child: const Text('复制邀请链接')),
                  TextButton(onPressed: _busy ? null : _close, child: const Text('退出这个房间')),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
