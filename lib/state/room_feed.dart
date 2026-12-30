import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/netease_api.dart';
import '../data/listen_room.dart';
import '../data/models.dart';

/// 每个多人房间单独持有聊天、待播和已播，退出后不复用。
class RoomFeed extends ChangeNotifier {
  RoomFeed(this.api, this.id, this.me, this.onMessage, {this.follow = false});
  final bool follow;

  /// 自己是主理人时，把歌加进播放队列；听众为 null。
  Future<void> Function(Song song)? hostAdd;
  bool get hosting => hostAdd != null;

  /// 房间歌单的版本号，主理人每改一次加一。
  int get listSequence => _queueSeq;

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

  /// 聊天页正在显示并且自己定时拉取，房间的定时刷新就不用再拉聊天。
  bool chatOpen = false;

  /// 正在回复的消息，和草稿一样切换分页时保留。
  RoomMessage? replyTo;

  /// 自己的昵称，用来判断有没有人 @ 我。
  String myName = '';

  /// 房间成员，和聊天里出现过的人一起作为 @ 的候选。
  List<SocialUser> members = const [];

  bool mentionsMe(RoomMessage message) =>
      message.uid != me && (message.quote?.uid == me || message.mentions(myName));

  /// 可以 @ 的人：最近说过话的在前，然后是房间成员。
  List<({int uid, String name, String? avatar})> get mentionable {
    final seen = <int>{me, 0};
    return [
      for (final m in messages.reversed)
        if (seen.add(m.uid))
          if (_known(m) case final who when who.name != '听友')
            (uid: m.uid, name: who.name, avatar: who.avatar),
      for (final u in members)
        if (seen.add(u.userId)) (uid: u.userId, name: u.nickname, avatar: u.avatarUrl),
    ];
  }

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
    final who = _known(message);
    if (who.avatar == null && message.uid > 0 && _asked.add(message.uid)) {
      _lookups.add(message.uid);
      unawaited(_lookUp());
    }
    return who;
  }

  ({String name, String? avatar}) _known(RoomMessage message) {
    final known = _people[message.uid];
    final name = message.name.trim();
    return (
      name: name.isEmpty || name == '听友' ? known?.name ?? '听友' : name,
      avatar: message.avatar ?? known?.avatar,
    );
  }

  /// 逐个查资料，不并发，避免一打开聊天就发出一批请求。
  Future<void> _lookUp() async {
    if (_lookingUp) return;
    _lookingUp = true;
    var found = 0;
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
          found++;
          // 攒几个人再刷新一次列表，进热闹的房间时不连刷几十次。
          if (found % 5 == 0) notifyListeners();
        } on ApiException catch (e) {
          // 被风控时停下，其余的人显示昵称首字。
          if (e.riskControl) _lookups.clear();
        }
      }
    } finally {
      _lookingUp = false;
      if (found % 5 != 0 && !_closed) notifyListeners();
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
    // 没有新消息、错误也没变时不通知，定时拉取不会每次都重建聊天页。
    var changed = earlier;
    final error = chatError;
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
        // 进房和翻历史取一整页；之后定时拉取只要最近的。
        limit: _first || earlier ? 100 : 30,
      );
      if (_closed) return;
      if (cursor != null) _pastCursors.add(cursor);
      if (_first || earlier || (_older == null && _pastCursors.isEmpty)) {
        _older = _pastCursors.contains(result.cursor) ? null : result.cursor;
      }
      final known = messages.map((m) => m.id).toSet();
      final added = result.messages.where((m) => known.add(m.id)).toList();
      if (added.isNotEmpty) changed = true;
      messages.addAll(added);
      for (final m in added) {
        // 服务端记录里出现了刚发的消息，换掉先显示的那条。
        if (!earlier && m.uid == me) {
          final sent = _local.where((l) => l.text == m.text).firstOrNull;
          if (sent != null) {
            _local.remove(sent);
            messages.remove(sent);
          }
        }
        if (m.avatar != null) _people[m.uid] = (name: m.name, avatar: m.avatar);
      }
      if (added.isNotEmpty) {
        messages.sort((a, b) {
          final order = a.time.compareTo(b.time);
          return order == 0 ? a.id.compareTo(b.id) : order;
        });
      }
      if (!earlier) {
        if (_first) changed = true;
        final latest = added.where((m) => m.uid != me).lastOrNull;
        final mention = added.where(mentionsMe).lastOrNull;
        if (_first) {
          // 进房时的历史消息不提醒。
        } else if (mention != null) {
          onMessage(
            '${sender(mention).name} ${mention.quote?.uid == me ? '回复了你' : '@ 了你'}：${mention.body}',
          );
        } else if (latest != null) {
          onMessage('${latest.name}：${latest.body}');
        }
        _first = false;
        chatError = null;
      }
    } catch (e) {
      if (earlier) {
        olderError = '历史消息加载失败';
      } else {
        final code = e is ApiException && e.code != null ? '（${e.code}）' : '';
        chatError = e is ApiException ? '聊天记录加载失败：${e.message}$code' : '聊天记录加载失败';
      }
    } finally {
      _fetching = false;
      if (!_closed) {
        if (changed || chatError != error) notifyListeners();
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

  /// 待播最多取这么多首，防止服务端一直说还有下一页。
  static const _queueLimit = 2000;

  /// 待播第一页没变时，隔这么久才重新取完整列表。
  static const _queueRecheck = Duration(seconds: 60);

  /// 主理人房有歌单版本号可比，隔久一点再核对一次。
  static const _followRecheck = Duration(minutes: 10);

  /// 上次完整取到的待播第一页，用来判断列表有没有变。
  List<String>? _queueHead;
  DateTime _queueAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 主理人房歌单的版本号（`listOperateSeq`），歌单被改过才会变。
  int _queueSeq = 0;

  Future<({List<RoomTrack> tracks, String? cursor})> _page(bool played, String? cursor) async {
    final page = await api.multiTracks(id, played: played, cursor: cursor);
    return (tracks: page.tracks, cursor: page.cursor == cursor ? null : page.cursor);
  }

  static List<RoomTrack> _followTracks(RoomData data) =>
      roomRows(data['songList']).map(RoomTrack.new).where((s) => roomNumber(s.id) > 0).toList();

  /// 主理人房的待播常有几百首。先取 15 首看有没有变，变了再按 500 首一页取完。
  Future<void> _loadFollowQueue() async {
    final list = tracks[false]!;
    final probe = await api.followPage(id, 0);
    if (_closed) return;
    final head = _followTracks(probe);
    final seq = roomNumber(probe['listOperateSeq']);
    final now = DateTime.now();
    if (_queueHead != null &&
        seq == _queueSeq &&
        head.isNotEmpty &&
        now.difference(_queueAt) < _followRecheck) {
      // 歌单没改过，只是往后放了几首：去掉放过的就行。
      final start = list.indexWhere((t) => t.id == head.first.id);
      final ahead = start < 0 ? const <RoomTrack>[] : list.skip(start).take(head.length).toList();
      if (listEquals([for (final t in ahead) t.id], [for (final t in head) t.id])) {
        list.removeRange(0, start);
        return;
      }
    }
    var all = head;
    if (probe['hasMore'] == true) {
      if (list.isEmpty) {
        list.addAll(head);
        _cursor[false] = '1';
        notifyListeners();
      }
      all = [];
      for (var page = 0; all.length < _queueLimit; page++) {
        final data = await api.followPage(id, page, size: 500);
        if (_closed) return;
        final next = _followTracks(data);
        all.addAll(next);
        if (next.isEmpty || data['hasMore'] != true) break;
      }
    }
    list
      ..clear()
      ..addAll(all);
    _cursor[false] = null;
    _queueHead = const [];
    _queueSeq = seq;
    _queueAt = now;
  }

  /// 刷新歌曲列表。已播一页一页加载；待播一次取完，定时刷新时只看第一页，变了才重新取完。
  /// [force] 不管第一页变没变都取完整的待播。
  Future<void> refreshTracks(bool played, {bool more = false, bool force = false}) async {
    if (_closed) return;
    if (follow && played) return;
    if (!played && force) _queueHead = null;
    if (!_loading.add(played)) {
      if (!more) _dirty.add(played);
      return;
    }
    notifyListeners();
    try {
      if (played) {
        final page = await _page(true, more ? _cursor[true] : null);
        if (_closed) return;
        if (!more) tracks[true]!.clear();
        tracks[true]!.addAll(page.tracks);
        _cursor[true] = page.cursor;
      } else if (follow) {
        await _loadFollowQueue();
      } else {
        await _loadQueue(more: more);
      }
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

  Future<void> _loadQueue({required bool more}) async {
    final list = tracks[false]!;
    final page = await _page(false, more ? _cursor[false] : null);
    if (_closed) return;
    final head = [for (final t in page.tracks) '${t.id}/${t.requester}'];
    if (!more) {
      if (listEquals(head, _queueHead) && DateTime.now().difference(_queueAt) < _queueRecheck) {
        return;
      }
      _queueHead = null;
    }
    // 接着加载或列表还空着：边取边显示。已有内容时取完再整体替换，列表不会跳动。
    final live = more || list.isEmpty;
    final all = live ? list : <RoomTrack>[];
    all.addAll(page.tracks);
    var cursor = page.cursor;
    final seen = <String>{};
    while (cursor != null && all.length < _queueLimit && seen.add(cursor)) {
      if (live) {
        _cursor[false] = cursor;
        notifyListeners();
      }
      final next = await _page(false, cursor);
      if (_closed) return;
      if (next.tracks.isEmpty && next.cursor == null) {
        cursor = null;
        break;
      }
      all.addAll(next.tracks);
      cursor = next.cursor;
    }
    if (!live) {
      list
        ..clear()
        ..addAll(all);
    }
    _cursor[false] = null;
    if (more) return;
    _queueHead = head;
    _queueAt = DateTime.now();
  }

  /// 推送是否可用。不可用时聊天页自己频繁拉取。
  bool Function() pushed = () => false;
  DateTime _polledAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 聊天页开着时定时调用：没有推送时每次都拉，拉取出错后 10 秒一次，推送可用时不拉。
  Future<void> pollChat() async {
    if (_closed || _fetching || chatId.isEmpty || pushed()) return;
    final now = DateTime.now();
    if (chatError != null && now.difference(_polledAt) < const Duration(seconds: 10)) return;
    _polledAt = now;
    await refreshChat();
  }

  /// 已显示但还没出现在服务端记录里的本人消息。
  final _local = <RoomMessage>[];
  int _localCount = 0;

  /// 官方的回复在正文开头 @ 对方。
  String replyPrefix(RoomMessage message) => '@${sender(message).name} ';

  /// 先把消息显示出来再发送，发送失败时撤下并抛出错误。
  Future<void> send(String text, {RoomMessage? replyTo}) async {
    if (_closed || chatId.isEmpty) throw const ApiException('聊天室尚未就绪');
    if (text.trim().isEmpty) return;
    final prefix = replyTo == null ? '' : replyPrefix(replyTo);
    final body = text.startsWith(prefix) ? text.trim() : '$prefix${text.trim()}';
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = messages.lastOrNull?.time ?? 0;
    final message = RoomMessage({
      'msgId': 'local-${_localCount++}',
      'sendTime': now > last ? now : last + 1,
      'sendUid': me,
      'text': body,
    });
    if (replyTo != null) {
      message.quote = (uid: replyTo.uid, name: sender(replyTo).name, text: replyTo.body);
    }
    _local.add(message);
    messages.add(message);
    notifyListeners();
    final referId = replyTo == null ? null : int.tryParse(replyTo.id);
    try {
      final quoted = await api.sendMultiChat(id, chatId, body, follow: follow, referId: referId);
      if (referId != null && !quoted) onMessage('回复已发送，但网易云没有带上引用');
    } catch (_) {
      _local.remove(message);
      messages.remove(message);
      if (!_closed) notifyListeners();
      rethrow;
    }
    unawaited(refreshChat());
  }

  Future<void> enqueue(String songId) async {
    if (_closed) throw const ApiException('已退出房间');
    await api.queueMultiSong(id, songId, follow: follow);
    await refreshTracks(false, force: true);
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
