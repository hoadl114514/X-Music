import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/netease_api.dart';
import '../data/listen_room.dart';

/// 每个多人房间单独持有聊天、待播和已播，退出后不复用。
class RoomFeed extends ChangeNotifier {
  RoomFeed(this.api, this.id, this.me, this.onMessage, {this.follow = false});
  final bool follow;
  final session = DateTime.now().microsecondsSinceEpoch.toString();
  String sequence = '';
  String? lastSong;
  int heard = 0;

  void record(MultiRoom room, String title, String artist) {
    sequence = room.sequence;
    if (!follow || room.songId == lastSong || roomNumber(room.songId) <= 0) return;
    lastSong = room.songId;
    heard++;
    final history = tracks[true]!;
    if (_currentTrack case final previous?) history.insert(0, previous);
    _currentTrack = RoomTrack({'songId': room.songId, 'name': title, 'artist': artist});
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
  bool hasMore(bool played) => _cursor[played] != null;
  bool loading(bool played) => _loading.contains(played);

  Future<void> refreshChat() async {
    if (_closed) return;
    if (_fetching) {
      _again = true;
      return;
    }
    _fetching = true;
    try {
      if (follow && chatId.isEmpty) return;
      final incoming = await api.multiChat(id, me, followChatId: follow ? chatId : null);
      if (_closed) return;
      final known = messages.map((m) => m.id).toSet();
      final added = incoming.where((m) => known.add(m.id)).toList();
      messages.addAll(added);
      messages.sort((a, b) => a.time.compareTo(b.time));
      if (messages.length > 200) messages.removeRange(0, messages.length - 200);
      final latest = added.where((m) => m.uid != me).lastOrNull;
      if (!_first && latest != null) onMessage('${latest.name}：${latest.text}');
      _first = false;
      chatError = null;
    } catch (_) {
      chatError = '聊天记录加载失败';
    } finally {
      _fetching = false;
      if (!_closed) {
        notifyListeners();
        if (_again) {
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
