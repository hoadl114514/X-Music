import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/netease_api.dart';
import '../data/listen_room.dart';

/// 每个多人房间单独持有聊天、待播和已播，退出后不复用。
class RoomFeed extends ChangeNotifier {
  RoomFeed(this.api, this.id, this.me, this.onMessage, {this.follow = false});
  final bool follow;

  /// 主理人房的入房编号，由服务端分配，见 [MultiRoom.session]。为空时不能发心跳。
  String session = '';
  String sequence = '';
  String? lastSong;
  int heard = 0;

  void record(MultiRoom room, String title, String artist, [String? cover]) {
    sequence = room.sequence;
    if (!follow || room.songId == lastSong || roomNumber(room.songId) <= 0) return;
    lastSong = room.songId;
    heard++;
    final history = tracks[true]!;
    if (_currentTrack case final previous?) history.insert(0, previous);
    _currentTrack = RoomTrack({
      'songId': room.songId,
      'name': title,
      'artist': artist,
      'coverUrl': ?cover,
    });
    if (history.length > 100) history.removeLast();
  }

  RoomTrack? _currentTrack;
  final NeteaseApi api;
  final String id;
  final int me;
  final void Function(String) onMessage;
  String chatId = '';
  final messages = <RoomMessage>[];
  final tracks = <bool, List<RoomTrack>>{false: [], true: []};
  final _cursor = <bool, String?>{};
  final _loading = <bool>{};
  final _dirty = <bool>{};
  final errors = <bool, String>{};
  String? chatError;
  bool _fetching = false;
  bool _again = false;
  bool _closed = false;
  bool _first = true;
  bool get loadingChat => _fetching;
  bool get hasEarlier => _older != null;
  String? _older;
  bool _wantEarlier = false;
  int tab = 0;
  String draft = '';
  String? olderError;
  final _pastCursors = <String>{};
  bool hasMore(bool played) => _cursor[played] != null;
  bool loading(bool played) => _loading.contains(played);

  final _people = <int, ({String name, String? avatar})>{};
  final _asked = <int>{};
  final _lookups = <int>[];
  bool _lookingUp = false;

  /// 消息发送者的昵称和头像。消息里没带头像时用这个人其他消息里的，都没有就查一次个人资料。
  ({String name, String? avatar}) sender(RoomMessage message) {
    final known = _people[message.uid];
    final avatar = message.avatar ?? known?.avatar;
    if (avatar == null && message.uid > 0 && _asked.add(message.uid)) {
      _lookups.add(message.uid);
      unawaited(_lookUp());
    }
    final name = message.name.trim();
    return (name: name.isEmpty || name == '听友' ? known?.name ?? '听友' : name, avatar: avatar);
  }

  /// 逐个查资料，不并发，避免一打开聊天就发出一批请求。
  Future<void> _lookUp() async {
    if (_lookingUp) return;
    _lookingUp = true;
    try {
      while (_lookups.isNotEmpty && !_closed) {
        final uid = _lookups.removeAt(0);
        try {
          final user = await api.userDetail(uid);
          if (_closed) return;
          _people[uid] = (
            name: user.nickname.isEmpty ? '听友' : user.nickname,
            avatar: user.avatarUrl,
          );
          notifyListeners();
        } on ApiException catch (e) {
          // 被风控时停下，其余的人显示昵称首字。
          if (e.riskControl) _lookups.clear();
        }
      }
    } finally {
      _lookingUp = false;
    }
  }

  Future<void> refreshChat({bool earlier = false}) async {
    if (_closed || (earlier && _older == null)) return;
    if (_fetching) {
      if (earlier) {
        _wantEarlier = true;
      } else {
        _again = true;
      }
      return;
    }
    final cursor = earlier ? _older : null;
    _fetching = true;
    if (earlier) {
      olderError = null;
      notifyListeners();
    }
    try {
      if (follow && chatId.isEmpty) {
        chatError = '等待聊天室连接';
        return;
      }
      final result = await api.multiChat(
        id,
        me,
        followChatId: follow ? chatId : null,
        cursor: cursor,
      );
      if (_closed) return;
      if (cursor != null) _pastCursors.add(cursor);
      if (_first || earlier || (_older == null && _pastCursors.isEmpty)) {
        _older = _pastCursors.contains(result.cursor) ? null : result.cursor;
      }
      final known = messages.map((m) => m.id).toSet();
      final added = result.messages.where((m) => known.add(m.id)).toList();
      messages.addAll(added);
      for (final m in added) {
        if (m.avatar != null) _people[m.uid] = (name: m.name, avatar: m.avatar);
      }
      messages.sort((a, b) {
        final order = a.time.compareTo(b.time);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
      if (!earlier) {
        final latest = added.where((m) => m.uid != me).lastOrNull;
        if (!_first && latest != null) onMessage('${latest.name}：${latest.text}');
        _first = false;
        chatError = null;
      }
    } catch (_) {
      if (earlier) {
        olderError = '历史消息加载失败';
      } else {
        chatError = '聊天记录加载失败';
      }
    } finally {
      _fetching = false;
      if (!_closed) {
        notifyListeners();
        if (_wantEarlier && hasEarlier) {
          _wantEarlier = false;
          unawaited(refreshChat(earlier: true));
        } else if (_again) {
          _again = false;
          unawaited(refreshChat());
        }
      }
    }
  }

  Future<void> refreshTracks(bool played, {bool more = false}) async {
    if (_closed) return;
    if (follow && played) return;
    if (!_loading.add(played)) {
      if (!more) _dirty.add(played);
      return;
    }
    notifyListeners();
    try {
      final cursor = more ? _cursor[played] : null;
      if (follow) {
        final index = roomNumber(cursor);
        final data = await api.followPage(id, index);
        if (_closed) return;
        if (!more) tracks[false]!.clear();
        tracks[false]!.addAll(
          roomRows(data['songList']).map(RoomTrack.new).where((s) => roomNumber(s.id) > 0),
        );
        _cursor[false] = data['hasMore'] == true ? '${index + 1}' : null;
        errors.remove(false);
        return;
      }
      final page = await api.multiTracks(id, played: played, cursor: cursor);
      if (_closed) return;
      if (!more) tracks[played]!.clear();
      tracks[played]!.addAll(page.tracks);
      _cursor[played] = page.cursor == cursor ? null : page.cursor;
      errors.remove(played);
    } catch (_) {
      errors[played] = '歌曲列表加载失败';
    } finally {
      _loading.remove(played);
      if (!_closed) {
        notifyListeners();
        if (_dirty.remove(played)) unawaited(refreshTracks(played));
      }
    }
  }

  Future<void> send(String text) async {
    if (_closed || chatId.isEmpty) throw const ApiException('聊天室尚未就绪');
    if (text.trim().isEmpty) return;
    await api.sendMultiChat(id, chatId, text.trim(), follow: follow);
    await refreshChat();
  }

  Future<void> enqueue(String songId) async {
    if (_closed) throw const ApiException('已退出房间');
    await api.queueMultiSong(id, songId, follow: follow);
    await refreshTracks(false);
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
