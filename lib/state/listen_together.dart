import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/netease_api.dart';
import '../data/listen_room.dart';
import '../data/models.dart';
import 'account_controller.dart';
import 'app_visibility.dart';
import 'player_controller.dart';

import 'room_feed.dart';
import 'room_im.dart';

/// 双人房仅在进房、收到云信事件、重连或手动刷新时读取快照。
class ListenTogether extends ChangeNotifier {
  ListenTogether({required this.api, required this.player, required this.account}) {
    account.addListener(_checkAccount);
  }

  final NeteaseApi api;
  final PlayerController player;
  final AccountController account;

  late final _im = RoomIm(api, _onEvent, _onMessage);
  RoomFeed? _feed;
  RoomFeed? get feed => _feed;
  bool get multi => _feed != null;
  bool get following => _feed?.follow ?? false;

  /// 自己是主理人：由本地播放器决定房间放什么，不照房间的状态改本地。
  bool get hosting => following && _host;
  String? get followUrl {
    if (!following) return null;
    return Uri(
      scheme: 'orpheus',
      host: 'nm',
      path: '/followListenTogether/enter',
      queryParameters: {
        'roomId': _roomId!,
        'inviterId': _inviterId!,
        'listenTogetherRefer': 'third_party_invite',
      },
    ).toString();
  }

  bool get realtime => _im.online;

  /// 云信连着并且收得到推送（收到过，或房间快照说消息走云信），可以少拉取。
  bool get pushed => _im.pushed;

  /// 上次通知页面时的连接状态。推送一条条来时只在状态变了才通知，不跟着每条消息重建页面。
  (bool, bool)? _shownLink;
  bool _disposed = false;
  int _generation = 0;
  int? _owner;
  Timer? _events;
  bool _again = false;
  final _origin = Object();
  String? notice;
  Timer? _clearNotice;

  void _announce(String text) {
    notice = text;
    notifyListeners();
    _clearNotice?.cancel();
    _clearNotice = Timer(const Duration(seconds: 5), () {
      notice = null;
      notifyListeners();
    });
  }

  final _pendingTypes = <int>{};

  // 推送决定刷新哪部分数据。播放指令和成员身份以服务端快照为准。
  void _onMessage(String payload) {
    final id = _roomId;
    final owner = _owner;
    if (id == null || owner == null) return;
    final data = decodeRoomMap(payload);
    final ext = decodeRoomMap(data['serverExt'] ?? data['server'] ?? data);
    for (final row in [
      data,
      decodeRoomMap(data['clientExt']),
      ext,
      decodeRoomMap(ext['content']),
    ]) {
      if (!visibleInRoom(row, id, owner)) return;
    }
    final type = int.tryParse('${ext['type']}');
    if (type == 20008 || type == 20007) return;
    _onEvent(type ?? -1);
  }

  void _onEvent([int type = -1]) {
    if (!active || _disposed) return;
    _pendingTypes.add(type);
    final link = (realtime, pushed);
    if (link != _shownLink) {
      _shownLink = link;
      notifyListeners();
    }
    _events ??= Timer(const Duration(milliseconds: 120), () {
      _events = null;
      final types = {..._pendingTypes};
      _pendingTypes.clear();
      final feed = _feed;
      if (types.contains(-1)) {
        unawaited(feed != null && appHidden.value ? _pull() : refresh());
      } else if (feed == null) {
        if (types.any((t) => t != 20000 && t != 20001)) {
          unawaited(_refreshMembers(ending: types.contains(20003)));
        }
        if (!types.contains(20003)) unawaited(_pull());
      } else {
        if (types.contains(0) || types.contains(30004)) {
          // 在后台时不取聊天，回到前台会刷新一次。
          if (!appHidden.value) unawaited(feed.refreshChat());
        }
        // 成员进出在热闹的房间里一直有，只用来更新人数：最多 30 秒读一次。
        final playback = types.any((t) => t != 0 && !_memberEvents.contains(t));
        final members =
            types.any(_memberEvents.contains) &&
            !appHidden.value &&
            DateTime.now().difference(_refreshedAt) > const Duration(seconds: 30);
        // 房间放什么由主理人自己决定，在后台时不用跟着推送反复读。
        if (!(hosting && appHidden.value) && (playback || members)) {
          if (members) _refreshedAt = DateTime.now();
          unawaited(_pull());
        }
        if (appHidden.value) {
          // 待播等回到前台再刷新。
        } else if (types.contains(30000) || types.contains(30008) || types.contains(40301)) {
          unawaited(feed.refreshTracks(false, force: true));
        }
      }
    });
  }

  /// 成员进房、离房的推送类型。
  static const _memberEvents = {20000, 20001};

  /// 每隔 5 秒检查一次要不要读房间状态。界面看得见时歌单隔几次才读一次；
  /// 在后台时只读播放状态，间隔也拉长，让手机的网络能休息。
  void _onPoll() {
    final since = DateTime.now().difference(_refreshedAt);
    if (pushed && since < realtimeRefreshEvery) return;
    if (appHidden.value) {
      // 这首放完了在等下一首时照常每次都读，免得停太久。
      if (_awaiting > 0) {
        _awaiting--;
      } else if (_failures > 0 && _failures <= _awaitPolls) {
        // 上次没读到，5 秒后就再试，不等满 15 秒。
      } else if (_polls++ % (hosting ? 12 : 3) != 0) {
        return;
      }
      _refreshedAt = DateTime.now();
      unawaited(_pull());
    } else {
      // 聊天页开着时它自己会拉聊天，这里不再重复拉。
      unawaited(refresh(queue: _polls++ % 3 == 0, chat: !(_feed?.chatOpen ?? false)));
    }
  }

  /// 刷新房间。[queue] 为 false 时不读待播列表，[chat] 为 false 时不读聊天。
  Future<void> refresh({bool queue = true, bool chat = true}) async {
    _refreshedAt = DateTime.now();
    final feed = _feed;
    if (feed == null) {
      await Future.wait([_refreshMembers(), _pull()]);
    } else {
      await Future.wait([
        _pull(),
        if (chat) feed.refreshChat(),
        if (queue) feed.refreshTracks(false),
      ]);
    }
  }

  void _checkAccount() {
    if (active && _owner != account.profile?.userId) _exit();
  }

  /// 应用重启后回到原房间：先查状态，还在房间里就不重复发送入房请求。
  Future<void> restoreRoom(String link, int owner, int tab) => _guard(() async {
    final parsed = parseLink(link);
    bool valid() => !_disposed && !active && account.profile?.userId == owner;
    if (parsed == null || !valid()) return;
    if (parsed.multi) {
      var room = parsed.follow
          ? await api.followStatus(parsed.roomId, parsed.inviterId)
          : await api.multiStatus();
      // 跟听断开一段时间后服务端会移出听众，用原邀请重新加入。
      if (parsed.follow && valid() && !room.closed && room.id != parsed.roomId) {
        room = await api.joinFollow(parsed.roomId, parsed.inviterId);
      }
      if (!valid() || room.closed || room.id != parsed.roomId) return;
      await _openMulti(
        room,
        followInviter: parsed.follow ? parsed.inviterId : null,
        initialTab: tab,
      );
    } else {
      final status = await api.listenTogetherStatus();
      if (!valid() || !status.inRoom || status.roomId != parsed.roomId) return;
      _enter(parsed.roomId, host: status.creatorId == owner, inviterId: parsed.inviterId);
      _im.start(status.chatId, _me?.nickname ?? '');
      await _pull();
    }
  });

  Future<void> createMulti() => _guard(() async {
    _requireLogin();
    final song = player.current;
    if (song == null) throw const ApiException('先播放一首歌，再创建多人房间');
    await _openMulti(await api.createMulti(song.id, player.position), host: true);
  });

  /// 用当前播放队列创建主理人房，自己当主理人。
  Future<void> createFollow(String title) => _guard(() async {
    _requireLogin();
    final songs = _hostQueue();
    final playing = roomNumber(player.current?.id);
    if (!songs.contains(playing)) throw const ApiException('先播放一首网易云的歌，再创建主理人房');
    final data = await api.createFollow(
      title,
      'NORMAL',
      jsonEncode({
        'mode': _hostMode,
        'originSongIds': songs,
        'playSongIds': songs,
        'playingSongId': playing,
      }),
    );
    final room = MultiRoom.follow(data);
    if (room.id.isEmpty) {
      throw RoomJoinException('网易云没有创建主理人房间', '创建回执：${describeRoomData(data)}');
    }
    await _openMulti(room, host: true, followInviter: '${account.profile!.userId}');
  });

  Future<void> resumeMulti() => _guard(() async {
    _requireLogin();
    await _openMulti(await api.multiStatus());
  });

  Future<void> _openMulti(
    MultiRoom room, {
    bool host = false,
    int initialTab = 0,
    String? followInviter,
  }) async {
    if (room.closed) throw const ApiException('房间已结束');
    if (room.id.isEmpty) throw const ApiException('当前账号没有可恢复的多人房间');
    if (_disposed) return;
    final uid = account.profile!.userId;
    _feed = RoomFeed(api, room.id, uid, _announce, follow: followInviter != null)
      ..tab = initialTab.clamp(0, 3)
      ..session = room.session
      ..myName = account.profile!.nickname
      ..pushed = () => pushed;
    _enter(room.id, host: host || uid == room.creator, inviterId: followInviter ?? '$uid');
    final feed = _feed!;
    feed.chatId = room.chatId;
    if (hosting) feed.hostAdd = player.playNext;
    unawaited(feed.refreshChat());
    unawaited(feed.refreshTracks(false));
    if (!feed.follow && feed.tab == 2) unawaited(feed.refreshTracks(true));
    try {
      await _applyMulti(room);
      if (hosting) await _takeOver(feed, room);
    } catch (_) {
      if (_feed == feed) _announce('已进房，当前歌曲加载失败');
    }
  }

  Future<void> _applyMulti(MultiRoom room) async {
    final feed = _feed;
    if (feed == null) return;
    if (room.closed || room.id != feed.id) {
      // 熄屏暂停久了放开了唤醒锁，心跳停了会被服务端移出。房间还在就用原邀请再进一次。
      if (!room.closed && _slept && feed.follow && !hosting && _inviterId != null) {
        _slept = false;
        MultiRoom? again;
        try {
          again = await api.joinFollow(feed.id, _inviterId!);
        } catch (_) {
          // 进不去就按不在房间处理。
        }
        if (_feed != feed) return;
        if (again != null && !again.closed && again.id == feed.id) return _applyMulti(again);
      }
      if (++_absent >= 2 || room.closed) _exit(reason: '房间已结束', release: true);
      return;
    }
    _absent = 0;
    _slept = false;
    if (room.session.isNotEmpty) feed.session = room.session;
    if (room.chatId.isNotEmpty) {
      if (feed.chatId != room.chatId) {
        feed.chatId = room.chatId;
        unawaited(feed.refreshChat());
      }
      _im.start(room.chatId, _me?.nickname ?? '');
      // 普通多人房的消息都走云信；主理人房要快照明说不是 SELFHOST 才算。
      if (room.imType.isNotEmpty) {
        _im.trusted = room.imType != 'SELFHOST';
      } else if (!feed.follow) {
        _im.trusted = true;
      }
    }
    _setMembers(room.users);
    feed.members = room.users;
    if (room.online > 0) {
      _online = room.online;
    } else if (feed.follow) {
      unawaited(_refreshOnline(feed));
    }
    notifyListeners();
    if (hosting) return _checkHost(feed, room);
    if (roomNumber(room.songId) <= 0) {
      if (feed.follow) _announce('已加入，等待主理人播放');
      return;
    }
    if (room.version > 0 && room.version < _version) return;
    if (room.version > 0) _version = room.version;
    await runZoned(() => player.asRoom(() => _followRoom(feed, room)), zoneValues: {_origin: true});
    if (_feed == feed) _wasPlaying = player.isPlaying;
  }

  /// 官方创建和换队列时最多带 1000 首，超过时取当前这首前后的。
  static const _hostQueueLimit = 1000;

  List<int> _hostQueue() {
    final ids = [
      for (final s in player.queue)
        if (int.tryParse(s.id) case final id? when id > 0) id,
    ];
    if (ids.length <= _hostQueueLimit) return ids;
    final at = max(0, ids.indexOf(roomNumber(player.current?.id)));
    final start = (at - _hostQueueLimit ~/ 2).clamp(0, ids.length - _hostQueueLimit);
    return ids.sublist(start, start + _hostQueueLimit);
  }

  String get _hostMode => player.repeat == Repeat.one
      ? 'SINGLE_LOOP'
      : player.shuffle
      ? 'RANDOM'
      : 'ORDER_LOOP';

  /// 上报用的播放状态。每次操作序号加一，改队列时歌单版本号也加一。
  RoomData _hostState(RoomFeed feed, {bool list = false}) {
    _seq = max(_seq, roomNumber(feed.sequence)) + 1;
    _listSeq = max(_listSeq, feed.listSequence) + (list ? 1 : 0);
    return {
      'roomId': feed.id,
      'operateSeq': _seq,
      'listOperateSeq': _listSeq,
      'progress': player.position.inMilliseconds,
      'mode': _hostMode,
      'playing': player.isPlaying,
      'playingSongId': roomNumber(player.current?.id),
    };
  }

  int _listSeq = 0;

  /// 主理人进房后接手播放：本地放的就是房间这首（刚创建也是）时用本地的，
  /// 否则（例如重启后回到自己的房间）先把房间的队列取回来。然后上报一次本地状态。
  Future<void> _takeOver(RoomFeed feed, MultiRoom room) async {
    if (roomNumber(room.songId) > 0 && player.current?.id != room.songId) {
      final page = await api.followPage(feed.id, 0, size: 500);
      final songs = await api.songDetails([
        room.songId,
        for (final row in roomRows(page['songList']))
          if (roomNumber(row['songId']) > 0 && '${row['songId']}' != room.songId)
            '${row['songId']}',
      ]);
      if (_feed != feed || songs.isEmpty) return;
      await runZoned(() async {
        await player.playQueue(songs, title: '主理人一起听');
        await player.seek(room.progress);
        if (!room.playing) await player.pause();
      }, zoneValues: {_origin: true});
      if (_feed != feed) return;
    }
    _remember();
    _lastQueue = [for (final s in player.queue) s.id];
    _hostSong = player.current?.id;
    await _reportChange(player.isPlaying ? 'PLAY' : 'PAUSE');
  }

  /// 连续几次读到房间和本地不一致。第一次可能是读早了，过 2 秒再读一次，还不一致就补报。
  int _drift = 0;

  /// 连续补报了几次。报了 [_repairLimit] 次还没用，说明服务端不接受，
  /// 之后每读到 [_slowRepair] 次不一致才再报一次，不然会一直发请求，很费电。
  int _repairs = 0;
  static const _repairLimit = 3;
  static const _slowRepair = 12;
  Timer? _verify;

  /// 服务端确认收到的歌。和本地不同时，下一次上报改成切歌。
  String? _hostSong;

  /// 切歌后开始加载的时间，加载完用来判断要不要重新对一次进度。
  DateTime? _loadingSince;

  /// 上报之后过一会儿读一次房间，确认服务端真的切过去了。
  void _verifySoon() {
    _verify?.cancel();
    final generation = _generation;
    _verify = Timer(const Duration(seconds: 2), () {
      if (generation == _generation) unawaited(_pull());
    });
  }

  void _checkHost(RoomFeed feed, MultiRoom room) {
    final song = player.current;
    final known = roomNumber(feed.sequence);
    if (song != null && room.songId == song.id) {
      feed.record(room, song.title, song.artist, song.coverUrl);
    }
    feed.sequence = '${max(known, roomNumber(room.sequence))}';
    if (song == null || _inFlight > 0 || player.isLoading) return;
    if (room.songId == song.id && room.playing == player.isPlaying) {
      _drift = _repairs = 0;
      return;
    }
    if (++_drift < (_repairs < _repairLimit ? 2 : _slowRepair)) {
      if (_repairs < _repairLimit) _verifySoon();
      return;
    }
    _drift = 0;
    final behind = room.songId != song.id;
    if (++_repairs == _repairLimit && behind) _announce('切歌没有同步到房间，正在重试');
    if (behind) _hostSong = null;
    unawaited(
      _reportChange(
        behind
            ? 'GOTO'
            : player.isPlaying
            ? 'PLAY'
            : 'PAUSE',
      ),
    );
  }

  /// 照房间切歌、对进度和播放状态。本地暂停后，只有房间的播放状态或歌曲变了才强制恢复。
  Future<void> _followRoom(RoomFeed feed, MultiRoom room) async {
    final start = DateTime.now();
    final changed = player.current?.id != room.songId;
    if (changed) {
      final songs = await api.songDetails([room.songId]);
      if (_feed != feed || songs.isEmpty) return;
      _awaiting = 0;
      await player.playQueue([songs.first], title: following ? '主理人一起听' : '多人一起听');
      if (_feed != feed) return;
      _announce('正在播放 · ${songs.first.title}');
      if (feed.tracks[true]!.isNotEmpty) unawaited(feed.refreshTracks(true));
      if (!appHidden.value) unawaited(feed.refreshTracks(false));
    }
    if (player.current?.id != room.songId) return;
    feed.record(room, player.current!.title, player.current!.artist, player.current!.coverUrl);
    final stateChanged = changed || room.songId != _roomSong || room.playing != _roomPlaying;
    _roomSong = room.songId;
    _roomPlaying = room.playing;
    // 本地暂停着、房间也没变化：尊重本地暂停，不拖进度也不恢复播放。
    if (!stateChanged && !player.isPlaying && room.playing) return;
    final target =
        room.progress + (room.playing ? DateTime.now().difference(start) : Duration.zero);
    if ((player.position - target).abs() > seekThreshold) await player.seek(target);
    if (_feed == feed && room.playing != player.isPlaying) {
      if (room.playing) {
        await player.play();
      } else {
        await player.pause();
      }
    }
  }

  bool _membersLoaded = false;

  void _setMembers(List<SocialUser> users) {
    if (users.isEmpty) return;
    final old = _users;
    _users = users;
    if (!_membersLoaded) {
      _membersLoaded = true;
      return;
    }
    final joined = users.where((u) => u.userId != _owner && !old.any((v) => v.userId == u.userId));
    final left = old.where((u) => u.userId != _owner && !users.any((v) => v.userId == u.userId));
    if (joined.isNotEmpty) {
      _announce('${joined.first.nickname} 加入了房间');
    } else if (left.isNotEmpty) {
      _announce('${left.first.nickname} 离开了房间');
    }
  }

  /// 双人房心跳间隔。
  static const heartbeatEvery = Duration(seconds: 20);

  /// 多人房的默认心跳间隔。服务端在心跳回执的 `heartBeatDuration` 里下发实际间隔，
  /// 超过这个间隔没收到心跳就把成员判为离开，之后的心跳返回 488。
  static const roomHeartbeatEvery = Duration(seconds: 5);

  /// 主理人房的默认心跳间隔，服务端用回执里的 `loopDuration` 调整。
  static const followHeartbeatEvery = Duration(seconds: 30);

  /// 云信已连接时，多人房仍按这个间隔兜底读一次状态，避免漏掉推送后停在上一首。
  static const realtimeRefreshEvery = Duration(seconds: 20);

  /// 定时检查的次数：每三次（15 秒）读一次待播，在后台时每三次读一次播放状态。
  int _polls = 0;

  /// 当前这首已经放完、在等房间切到下一首时，后台还要连续读几次。
  /// 有上限：主理人停了很久时不会一直频繁读。
  int _awaiting = 0;
  static const _awaitPolls = 12;

  /// 进度差超过这么多才跳，免得每次轮询都抖一下。
  static const seekThreshold = Duration(milliseconds: 1500);

  String? _roomId;
  String? _inviterId;
  bool _host = false;
  bool _busy = false;
  List<SocialUser> _users = const [];
  Timer? _poll;
  Timer? _heartbeat;
  Duration _beatEvery = heartbeatEvery;
  Timer? _beatRetry;
  DateTime _refreshedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool? _roomPlaying;
  String? _roomSong;

  /// 房间因失效或结束而被动退出时的原因，下次进房前保留给页面显示。
  String? ended;
  bool _beating = false;
  int _missedBeats = 0;
  String? _beatWarning;
  String? get heartbeatWarning => _beatWarning;

  Future<void> retrySync() async {
    await Future.wait([refresh(), if (_missedBeats > 0) _sendHeartbeat()]);
  }

  bool _polling = false;
  int _failures = 0;

  /// 进房间的时间和连续几次查到「不在房间」。刚进房间时状态接口可能还没更新，
  /// 所以过了 [_grace] 且连续两次不在房间才认为房间结束了。
  DateTime _enteredAt = DateTime.now();
  int _absent = 0;
  static const _grace = Duration(seconds: 15);

  /// 自己发过的指令序号（最近 64 条），用来认出快照里哪条是自己的。
  final _sent = Queue<int>();
  int _seq = 0;
  int _version = 0;

  /// 最近处理过的远端指令，避免重复应用。
  (int, int, int)? _seen;
  ListenTogetherCommand? _remote;
  DateTime _remoteAt = DateTime.now();

  /// 上次上报 / 应用时的状态，用来判断这次播放器变化要不要上报。
  String? _lastSongId;
  bool? _lastPlaying;
  List<String> _lastQueue = const [];

  /// 本地上报的链：列表和指令按顺序发。
  Future<void>? _reporting;
  int _inFlight = 0;

  /// 最近一次本地上报完成的时间：比它早发出的快照请求拿到的是旧状态，不照着做。
  DateTime _localAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 刚上报、房间还没反映出来的列表，和等它的期限。
  List<String>? _pendingQueue;
  DateTime _pendingUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static const _pendingWindow = Duration(seconds: 8);
  Duration _lastPosition = Duration.zero;
  DateTime _lastPositionAt = DateTime.now();

  String? get roomId => _roomId;
  bool get active => _roomId != null;

  /// 自己是不是房主。
  bool get isHost => _host;
  bool get busy => _busy;

  /// 连续几次拉不到房间状态：页面上提示连接不稳。
  bool get struggling => _failures > 0 || _beatWarning != null;

  /// 房间里的人（包括自己）。
  List<SocialUser> get users => _users;

  /// 房间里的人数。多人房和主理人房的 [users] 可能只是一部分人，优先用服务端给的在线人数。
  /// 主理人房还没取到人数时为 null，不拿名单长度冒充。
  int? get memberCount => _online > 0
      ? _online
      : following
      ? null
      : _users.length;
  int _online = 0;
  DateTime _onlineAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 状态接口没带人数时，每 30 秒从公开的分享页接口取一次。
  Future<void> _refreshOnline(RoomFeed feed) async {
    final now = DateTime.now();
    if (now.difference(_onlineAt) < const Duration(seconds: 30)) return;
    _onlineAt = now;
    try {
      final online = await api.followOnline(feed.id, _inviterId ?? '0');
      if (_feed != feed || online <= 0) return;
      _online = online;
      notifyListeners();
    } on ApiException {
      // 人数取不到不影响一起听，下次再取。
    }
  }

  /// 邀请链接：好友用网易云音乐打开就能加入。格式见 NeteaseCloudMusicApi issue #1676。
  String? get inviteLink {
    final room = _roomId;
    if (room == null) return null;
    final inviter = _inviterId ?? '${account.profile?.userId ?? 0}';
    if (following) {
      return Uri.https('st.music.163.com', '/listen-together/multishare/index.html', {
        'roomId': room,
        'inviterUid': inviter,
        'isFLT': 'true',
        'roomType': 'normal',
      }).toString();
    }
    if (multi) {
      return 'https://st.music.163.com/listen-together/multishare/index.html?roomId=${Uri.encodeQueryComponent(room)}&inviterUid=$inviter';
    }
    final song = player.current?.id ?? '';
    return 'https://st.music.163.com/listen-together/share/?songId=$song&roomId=$room&inviterId=$inviter';
  }

  /// 从邀请链接里取房间号和邀请人；不是一起听链接时返回 null。
  static ({String roomId, String inviterId, bool multi, bool follow})? parseLink(String text) {
    final match = RegExp(r'https?://\S+').firstMatch(text.trim());
    final uri = Uri.tryParse(match?.group(0) ?? text.trim());
    final room = uri?.queryParameters['roomId'];
    final follow =
        uri?.queryParameters['isFLT']?.toLowerCase() == 'true' ||
        uri?.path == '/followListenTogether/enter' ||
        (room?.startsWith('fl_') ?? false);
    final multi =
        follow ||
        uri?.path == '/multiListenTogether/joinRoom' ||
        (uri?.queryParameters.containsKey('inviterUid') ?? false);
    final inviter = uri?.queryParameters['inviterUid'] ?? uri?.queryParameters['inviterId'];
    if (multi && roomNumber(inviter) <= 0) return null;
    if (room == null || room.isEmpty || inviter == null || inviter.isEmpty) return null;
    return (roomId: room, inviterId: inviter, multi: multi, follow: follow);
  }

  /// 开一个房间，自己当房主。当前有在放的歌就把播放列表同步进去。
  Future<void> createRoom() => _guard(() async {
    _requireLogin();
    final (id, chat) = await api.listenTogetherCreate();
    await api.listenTogetherCheck(id);
    _enter(id, host: true, inviterId: '${account.profile!.userId}');
    _im.start(chat, _me?.nickname ?? '');
    await _reportQueue(force: true);
    await _report('GOTO');
  });

  /// 用邀请链接加入别人的房间：拉一次快照，跟上房间正在放的歌和进度。
  Future<void> join(String link) => _guard(() async {
    _requireLogin();
    final parsed = parseLink(link);
    if (parsed == null) throw const ApiException('这不是一起听的邀请链接');
    if (parsed.follow) {
      final room = await api.joinFollow(parsed.roomId, parsed.inviterId);
      await _openMulti(room, followInviter: parsed.inviterId);
      return;
    }
    if (parsed.multi) {
      await _openMulti(await api.joinMulti(parsed.roomId, parsed.inviterId));
      return;
    }
    if (!await api.listenTogetherCheck(parsed.roomId)) {
      throw const ApiException('房间已关闭或人数已满');
    }
    final chat = await api.listenTogetherAccept(parsed.roomId, parsed.inviterId);
    _enter(parsed.roomId, host: false, inviterId: parsed.inviterId);
    _im.start(chat, _me?.nickname ?? '');
    await _pull();
  });

  /// 退出房间。任一方结束，整个房间就结束了。
  Future<void> leave() => _guard(() async {
    final id = _roomId;
    final wasMulti = multi;
    final feed = _feed;
    _exit();
    if (feed != null && feed.follow) {
      await api.exitFollow(feed.id, feed.session, feed.heard);
      return;
    }
    if (id != null) {
      if (wasMulti) {
        await api.exitMulti(id);
      } else {
        await api.listenTogetherEnd(id);
      }
    }
  });

  void _requireLogin() {
    if (active) throw const ApiException('请先退出当前房间');
    if (!account.isLoggedIn) throw const ApiException('登录后才能一起听', code: 301);
  }

  Future<void> _guard(Future<void> Function() body) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await body();
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _enter(String id, {required bool host, required String inviterId}) {
    if (_disposed) throw const ApiException('页面已关闭');
    _generation++;
    _owner = account.profile?.userId;
    _roomId = id;
    _shownLink = null;
    _slept = false;
    player.removeListener(_holdLocks);
    appHidden.removeListener(_holdLocks);
    player.addListener(_holdLocks);
    appHidden.addListener(_holdLocks);
    _holdLocks();
    _host = host;
    _inviterId = inviterId;
    _seq = _listSeq = _drift = _repairs = 0;
    _hostSong = null;
    _loadingSince = null;
    _version = 0;
    _sent.clear();
    _seen = null;
    _remote = null;
    _failures = 0;
    _absent = 0;
    _enteredAt = DateTime.now();
    _lastSongId = player.current?.id;
    _lastPlaying = player.isPlaying;
    _lastQueue = const [];
    _reporting = null;
    _inFlight = 0;
    _pendingQueue = null;
    _localAt = DateTime.fromMillisecondsSinceEpoch(0);
    _users = [?_me];
    _online = 0;
    _onlineAt = DateTime.fromMillisecondsSinceEpoch(0);
    _membersLoaded = false;
    ended = null;
    _roomPlaying = null;
    _roomSong = null;
    _remember();
    if (multi) {
      _refreshedAt = DateTime.now();
      _polls = 1;
      _awaiting = 0;
      _poll = Timer.periodic(const Duration(seconds: 5), (_) => _onPoll());
      // 多人房和主理人房由房间决定放哪首，本地不能切歌、拖进度或换队列。
      if (hosting) {
        player.addListener(_onPlayer);
      } else {
        player.lockControls(
          following ? '主理人房间由主理人控制播放，退出房间后才能切歌' : '多人房间请在「点歌」里推歌，退出房间后才能自由切歌',
          onEnd: () {
            if (_roomId != id) return;
            _awaiting = _awaitPolls;
            unawaited(appHidden.value ? _pull() : refresh());
          },
        );
        player.addListener(_onRoomPlayer);
      }
      _wasPlaying = player.isPlaying;
      _beatEvery = following ? followHeartbeatEvery : roomHeartbeatEvery;
      // 入房后立即上报一次，再按服务端下发的间隔续上。
      unawaited(_sendHeartbeat());
    } else {
      player.addListener(_onPlayer);
      unawaited(_refreshMembers());
      _beatEvery = heartbeatEvery;
      _scheduleBeat();
    }
    notifyListeners();
  }

  /// 熄屏暂停（或等主理人放歌）时最多撑这么久，之后放开唤醒锁和 Wi-Fi 锁让手机休眠。
  /// 被服务端移出后，回到前台或下次拉状态时用原邀请重新进房。
  static const quietHold = Duration(minutes: 3);
  bool _cpuHeld = false;
  bool _wifiHeld = false;
  Timer? _quietTimer;
  bool _quietOver = false;

  /// 放开过锁：之后发现不在房间里时先试着重新进房。
  bool _slept = false;

  /// 亮屏时手机本来就醒着，不用锁。熄屏播放时系统媒体服务让 CPU 保持工作，
  /// 这里只持 Wi-Fi 锁；熄屏没在播放时再持 CPU 锁，都只撑 [quietHold]。
  void _holdLocks() {
    final inRoom = _roomId != null;
    final hidden = appHidden.value;
    final playing = player.isPlaying;
    final quiet = inRoom && hidden && !playing;
    if (!quiet) {
      _quietTimer?.cancel();
      _quietTimer = null;
      _quietOver = false;
    } else if (_quietTimer == null && !_quietOver) {
      _quietTimer = Timer(quietHold, () {
        _quietOver = true;
        _slept = true;
        _holdLocks();
      });
    }
    final cpu = quiet && !_quietOver;
    final wifi = inRoom && hidden && (playing || !_quietOver);
    if (cpu != _cpuHeld) {
      _cpuHeld = cpu;
      unawaited(RoomIm.hold(cpu ? quietHold.inMinutes : 0));
    }
    if (wifi != _wifiHeld) {
      _wifiHeld = wifi;
      unawaited(RoomIm.holdWifi(wifi));
    }
  }

  bool _wasPlaying = false;

  /// 多人房里本地从暂停恢复播放时，先按房间进度对齐一次。
  void _onRoomPlayer() {
    final playing = player.isPlaying;
    final resumed = playing && !_wasPlaying;
    _wasPlaying = playing;
    if (resumed && Zone.current[_origin] != true && !player.isLoading) unawaited(refresh());
  }

  void _scheduleBeat() {
    _heartbeat?.cancel();
    if (_roomId == null) return;
    _heartbeat = Timer(_beatEvery, () => unawaited(_sendHeartbeat()));
  }

  /// [release] 表示房间已经结束：还要告诉服务端离开，
  /// 不然账号会一直挂在这个房间里，进不了别的主理人房。
  void _exit({String? reason, bool release = false}) {
    if (release) {
      if (_feed case final feed? when feed.follow) {
        unawaited(
          api.exitFollow(feed.id, feed.session, feed.heard).catchError((Object _) {
            // 退不掉也没关系，下次进房时会再退一次。
          }),
        );
      }
    }
    player.removeListener(_onPlayer);
    player.removeListener(_onRoomPlayer);
    if (_feed != null) player.unlockControls();
    if (reason != null) ended = reason;
    _poll?.cancel();
    _heartbeat?.cancel();
    _beatRetry?.cancel();
    _verify?.cancel();
    _beating = false;
    _beatWarning = null;
    _missedBeats = 0;
    _generation++;
    _clearNotice?.cancel();
    notice = null;
    _pendingTypes.clear();
    _events?.cancel();
    _events = null;
    _polling = _again = false;
    _im.close();
    _feed?.dispose();
    _feed = null;
    _poll = _heartbeat = null;
    _roomId = null;
    player.removeListener(_holdLocks);
    appHidden.removeListener(_holdLocks);
    _holdLocks();
    _inviterId = null;
    _host = false;
    _users = const [];
    if (!_disposed) notifyListeners();
  }

  SocialUser? get _me => switch (account.profile) {
    final p? => SocialUser(userId: p.userId, nickname: p.nickname, avatarUrl: p.avatarUrl),
    null => null,
  };

  // ---- 本地 → 房间 ----

  /// 播放器变了就上报：换列表报列表，换歌报 GOTO，播放 / 暂停报 PLAY / PAUSE，拖进度报 SEEK。
  /// 刚照着房间指令操作过的变化不报。
  ///
  /// 加载中的变化先不记：等这首加载完再和切歌前的状态比，不然加载中记下了新歌，
  /// 加载完就认不出换过歌，房间收不到 GOTO。
  ///
  /// 主理人房例外：和官方一样，切歌时立即上报，不等加载，不然网络慢时听众一直停在上一首。
  void _onPlayer() {
    if (_roomId == null) return;
    if (Zone.current[_origin] == true) {
      _remember();
      return;
    }
    final song = player.current?.id;
    final former = _lastSongId;
    if (player.isLoading) {
      if (!hosting || song == former) return;
      _loadingSince = DateTime.now();
    }
    final playing = player.isPlaying;
    // 加载花了一会儿：听众已经先放起来了，按实际进度再对一次。
    var late = false;
    if (!player.isLoading) {
      if (_loadingSince case final since?) {
        late = DateTime.now().difference(since) > const Duration(seconds: 1);
      }
      _loadingSince = null;
    }
    final command = song != former
        ? 'GOTO'
        : playing != _lastPlaying
        ? (playing ? 'PLAY' : 'PAUSE')
        : late || _jumped()
        ? 'SEEK'
        : null;
    _remember();
    if (command != null) {
      _remote = null;
      _drift = _repairs = 0;
    }
    if (command != null || !listEquals(player.queue.map((s) => s.id).toList(), _lastQueue)) {
      unawaited(_reportChange(command, former: former));
    }
  }

  /// 先报列表再报指令：从歌单点歌时换了列表，房间得先有这个列表，GOTO 才指得到新歌。
  /// 并行发的话 GOTO 可能先到，指向房间列表里没有的歌。
  Future<void> _reportChange(String? command, {String? former}) {
    final generation = _generation;
    final previous = _reporting;
    _inFlight++;
    final next = () async {
      try {
        await previous;
        if (generation != _generation) return;
        await _reportQueue();
        if (generation == _generation && command != null) await _report(command, former: former);
      } finally {
        if (generation == _generation && --_inFlight == 0 && _again) {
          _again = false;
          unawaited(_pull());
        }
      }
    }();
    return _reporting = next;
  }

  void _remember() {
    _lastSongId = player.current?.id;
    _lastPlaying = player.isPlaying;
    _lastPosition = player.position;
    _lastPositionAt = DateTime.now();
  }

  /// 进度和按时间推算的位置差了 3 秒以上，算拖了进度条。
  bool _jumped() {
    final elapsed = (_lastPlaying ?? false)
        ? DateTime.now().difference(_lastPositionAt)
        : Duration.zero;
    return (player.position - (_lastPosition + elapsed)).abs() > const Duration(seconds: 3);
  }

  Future<void> _reportQueue({bool force = false}) async {
    final id = _roomId;
    final me = account.profile?.userId;
    if (id == null || me == null) return;
    final ids = [for (final s in player.queue) s.id];
    if (ids.isEmpty || (!force && listEquals(ids, _lastQueue))) return;
    _lastQueue = ids;
    if (_feed case final feed? when hosting) {
      try {
        await api.followQueue(id, _hostQueue(), _hostState(feed, list: true));
        feed.sequence = '$_seq';
        if (_roomId == id) unawaited(feed.refreshTracks(false, force: true));
      } catch (e) {
        if (_roomId == id) {
          _lastQueue = const [];
          _announce('待播同步失败：$e');
        }
      }
      return;
    }
    _pendingQueue = ids;
    _pendingUntil = DateTime.now().add(_pendingWindow);
    _localAt = DateTime.now();
    try {
      await api.listenTogetherSyncList(id, userId: me, version: ++_version, songIds: ids);
    } catch (_) {
      if (_roomId == id) {
        _lastQueue = const [];
        _pendingQueue = null;
        _announce('列表同步失败，请重新同步');
      }
    } finally {
      if (_roomId == id) _localAt = DateTime.now();
    }
  }

  Future<void> _report(String command, {String? former}) async {
    final id = _roomId;
    final song = player.current;
    if (id == null || song == null) return;
    if (_feed case final feed? when hosting) {
      await _reportHost(feed, command);
      return;
    }
    former ??= _lastSongId;
    final seq = ++_seq;
    _sent.add(seq);
    while (_sent.length > 64) {
      _sent.removeFirst();
    }
    try {
      await api.listenTogetherCommand(
        id,
        command: command,
        songId: song.id,
        playing: player.isPlaying,
        progress: player.position,
        clientSeq: seq,
        formerSongId: command == 'GOTO' && former != null && former != song.id ? former : '-1',
      );
      if (_roomId == id && command == 'GOTO') await _sendHeartbeat();
    } catch (_) {
      if (_roomId == id) _announce('播放同步失败，请重新同步');
    } finally {
      if (_roomId == id) _localAt = DateTime.now();
    }
  }

  /// 主理人的操作。断网时隔 1 秒、3 秒重试，期间又有新操作就让后面那次报。
  Future<void> _reportHost(RoomFeed feed, String command) async {
    for (var attempt = 0; ; attempt++) {
      final song = player.current;
      if (song == null || _feed != feed) return;
      final moved = song.id != _hostSong;
      // 上次切歌没报上时，这次不管是什么操作都先让房间换到当前这首。
      final operate = moved
          ? 'GOTO'
          : command == 'GOTO' || command == 'SEEK'
          ? 'PROGRESS'
          : command;
      try {
        await api.followOperate(feed.id, operate, song.id, _hostState(feed));
        if (_feed != feed) return;
        feed.sequence = '${max(_seq, roomNumber(feed.sequence))}';
        _hostSong = song.id;
        if (moved) {
          // 不等心跳和歌单，免得网络慢时挡住下一次切歌。
          unawaited(_sendHeartbeat());
          if (!appHidden.value) unawaited(feed.refreshTracks(false));
          if (_repairs < _repairLimit) _verifySoon();
        }
        return;
      } catch (e) {
        if (_feed != feed) return;
        final retry = e is ApiException && e.network && attempt < 2;
        if (!retry) {
          _announce('播放同步失败：$e');
          if (_repairs < _repairLimit) _verifySoon();
          return;
        }
        await Future<void>.delayed(Duration(seconds: attempt == 0 ? 1 : 3));
        if (_feed != feed || _inFlight > 1) return;
      }
    }
  }

  Future<void> _sendHeartbeat() async {
    final id = _roomId;
    final feed = _feed;
    if (id != null && feed != null) {
      if (_beating) return;
      if (feed.follow && feed.session.isEmpty) return _scheduleBeat();
      _beating = true;
      _beatRetry?.cancel();
      var retrying = false;
      try {
        final RoomBeat beat;
        if (feed.follow) {
          final current = hosting ? player.current?.id : feed.lastSong;
          final matched = current != null && player.current?.id == current;
          beat = await api.followHeartbeat(
            id,
            feed.session,
            current ?? '0',
            matched ? player.position : Duration.zero,
            matched && player.isPlaying,
            feed.sequence.isEmpty ? '0' : feed.sequence,
          );
        } else {
          beat = await api.multiHeartbeat(id);
        }
        if (_feed != feed) return;
        if (beat.closed) {
          _exit(reason: '房间已结束', release: true);
          return;
        }
        if (beat.every case final every?) _beatEvery = every;
        // 心跳回执带着房间当前的歌：和本地不一致说明漏了推送，立即读一次状态。
        final song = beat.songId;
        final behind = song != null && song != player.current?.id;
        final missed = behind || (!hosting && beat.sequence > roomNumber(feed.sequence));
        // 主理人的操作序号要接着服务端的往上加，太小的会被当成旧操作。
        if (hosting && beat.sequence > roomNumber(feed.sequence)) {
          feed.sequence = '${beat.sequence}';
        }
        if (missed && !_polling) unawaited(_pull());
        _missedBeats = 0;
        if (_beatWarning != null) {
          _beatWarning = null;
          notifyListeners();
        }
      } catch (error) {
        if (_feed != feed) return;
        final apiError = error is ApiException ? error : null;
        if (apiError?.code == roomTakenOverCode) {
          _exit(reason: '已在另一台设备上继续一起听');
          return;
        }
        if (apiError?.code == roomExpiredCode) {
          final gone = await _confirmGone(feed);
          if (_feed != feed) return;
          if (gone) {
            _exit(reason: feed.follow ? '主理人房间已结束，或你已离开房间' : '房间已失效，请重新加入', release: true);
            return;
          }
        }
        _missedBeats++;
        final auth = apiError?.needsLogin == true || apiError?.riskControl == true;
        // 网络短暂断开时每 3 秒重试，连续三次还不行再等下一次心跳。
        if (_missedBeats % 4 != 0 && apiError?.network == true && !auth) {
          retrying = true;
          _beatRetry = Timer(const Duration(seconds: 3), () {
            if (_feed == feed) unawaited(_sendHeartbeat());
          });
        }
        if (auth || _missedBeats >= 2) {
          final warning = apiError?.needsLogin == true
              ? '心跳失败，请重新登录'
              : apiError?.riskControl == true
              ? '心跳失败，需网易云验证'
              : apiError?.code != null
              ? '心跳失败（${apiError?.code}）'
              : '房间心跳失败';
          if (_beatWarning != warning) {
            _beatWarning = warning;
            notifyListeners();
          }
        }
      } finally {
        if (_feed == feed) {
          _beating = false;
          if (!retrying) _scheduleBeat();
        }
      }
      return;
    }
    final song = player.current;
    if (id == null) return;
    try {
      if (song != null) {
        await api.listenTogetherHeartbeat(
          id,
          songId: song.id,
          playing: player.isPlaying,
          progress: player.position,
        );
      }
    } catch (_) {
    } finally {
      if (_roomId == id && _feed == null) _scheduleBeat();
    }
  }

  /// 心跳说房间失效时再查一次状态：确实不在房间里才退出。还在房间里就更新入房编号，下次再试。
  Future<bool> _confirmGone(RoomFeed feed) async {
    try {
      final room = feed.follow
          ? await api.followStatus(feed.id, _inviterId ?? '0')
          : await api.multiStatus();
      if (room.closed || room.id != feed.id) return true;
      if (room.session.isNotEmpty) feed.session = room.session;
      return false;
    } catch (_) {
      return false;
    }
  }

  // ---- 房间 → 本地 ----

  /// 拉一次房间快照，有别人的新指令就照着做。
  Future<void> _pull() async {
    final id = _roomId;
    if (id == null) return;
    if (_polling || _inFlight > 0) {
      _again = true;
      return;
    }
    _polling = true;
    _again = false;
    final generation = _generation;
    final startedAt = DateTime.now();
    try {
      if (multi) {
        final room = following ? await api.followStatus(id, _inviterId!) : await api.multiStatus();
        if (_generation != generation) return;
        await _applyMulti(room);
      } else {
        final snap = await api.listenTogetherSnapshot(id);
        if (_generation != generation) return;
        if (snap.version > _version) _version = snap.version;
        if (_inFlight > 0 || startedAt.isBefore(_localAt)) return;
        await runZoned(() => _apply(snap), zoneValues: {_origin: true});
      }
      if (generation != _generation) return;
      final failed = _failures > 0;
      _failures = 0;
      if (failed) notifyListeners();
    } catch (_) {
      if (_generation == generation) {
        _failures++;
        notifyListeners();
      }
    } finally {
      if (generation == _generation) {
        _polling = false;
        // 期间来的推送只需要再读一次状态，不要变成连聊天、待播一起读的全量刷新。
        if (_again && _inFlight == 0) {
          _again = false;
          unawaited(_pull());
        }
      }
    }
  }

  @visibleForTesting
  Future<void> pullNow() => _pull();

  bool _isOurs(ListenTogetherCommand c) =>
      c.userId == account.profile?.userId && _sent.contains(c.clientSeq);

  Future<void> _apply(ListenTogetherSnapshot snap) async {
    final generation = _generation;
    final c = snap.command;
    if (c != null && c.serverTime > 0 && c.serverTime < (_seen?.$1 ?? 0)) return;
    if (c != null && c.clientSeq > _seq) _seq = c.clientSeq;
    final ids = snap.songIds;
    // 刚换了列表、房间还没跟上：先不照房间的旧列表改回去，等一会儿再看。
    if (_pendingQueue case final pending?) {
      if (listEquals(ids, pending) || !DateTime.now().isBefore(_pendingUntil)) {
        _pendingQueue = null;
      } else {
        return;
      }
    }
    final listChanged = ids.isNotEmpty && !listEquals(ids, _lastQueue);
    final fresh = c != null && !_isOurs(c) && _seen != (c.serverTime, c.userId, c.clientSeq);
    final prior = _seen;
    if (c != null) _seen = (c.serverTime, c.userId, c.clientSeq);
    if (fresh) {
      if (prior != null || _host) {
        _announce(
          c.songId != player.current?.id
              ? '对方切换了歌曲'
              : c.playing != player.isPlaying
              ? (c.playing ? '对方继续播放' : '对方暂停了播放')
              : '对方调整了进度',
        );
      }
      _remote = c;
      _remoteAt = DateTime.now();
    }
    // 房间的歌单换了（别人换的）：换成房间的歌单。
    if (listChanged) {
      _lastQueue = ids;
      final queueIds = [for (final s in player.queue) s.id];
      if (!listEquals(ids, queueIds)) {
        await _replaceQueue(ids, songId: (fresh ? c : _remote)?.songId);
      }
    }
    if (generation != _generation) return;
    final remote = _remote;
    if (remote == null) return;
    // 别人的新指令照着做；旧指令只在进度偏得太多时校正一下。
    if (fresh || listChanged) {
      await _follow(remote);
    } else if (remote.playing && player.isPlaying && player.current?.id == remote.songId) {
      await _seekIfOff(remote);
    }
  }

  Future<void> _replaceQueue(List<String> ids, {String? songId}) async {
    final generation = _generation;
    final known = {for (final s in player.queue) s.id: s};
    final missing = [
      for (final id in ids)
        if (!known.containsKey(id)) id,
    ];
    if (missing.isNotEmpty) {
      for (final s in await api.songDetails(missing)) {
        known[s.id] = s;
      }
    }
    final songs = [for (final id in ids) ?known[id]];
    if (generation != _generation || songs.isEmpty || _inFlight > 0) return;
    final start = songId == null
        ? 0
        : songs.indexWhere((s) => s.id == songId).clamp(0, songs.length - 1);
    // 当前这首还在新歌单里就不打断（房主私人 FM 续歌时，歌单会一直变长）。
    await player.syncQueue(songs, start: start, title: '一起听');
  }

  /// 照着房间指令：切到那首歌，跳到推算的进度，播放或暂停。
  Future<void> _follow(ListenTogetherCommand c) async {
    final generation = _generation;
    if (player.current?.id != c.songId) {
      final i = player.queue.indexWhere((s) => s.id == c.songId);
      if (i >= 0) {
        await player.jumpTo(i);
      } else {
        final songs = await api.songDetails([c.songId]);
        if (generation != _generation || songs.isEmpty || _remote != c) return;
        await player.playNext(songs.first);
        final j = player.queue.indexWhere((s) => s.id == c.songId);
        if (j >= 0) await player.jumpTo(j);
      }
    }
    if (_remote != c || generation != _generation) return;
    await _seekIfOff(c);
    if (_remote != c || generation != _generation) return;
    if (c.playing && !player.isPlaying) {
      await player.play();
    } else if (!c.playing && player.isPlaying) {
      await player.pause();
    }
    _remember();
  }

  Future<void> _seekIfOff(ListenTogetherCommand c) async {
    final target = c.positionAt(DateTime.now(), receivedAt: _remoteAt);
    if ((player.position - target).abs() > seekThreshold) {
      await player.seek(target);
    }
  }

  /// 刷新成员；房间确实没了就退出。
  Future<void> _refreshMembers({bool ending = false}) async {
    final generation = _generation;
    final id = _roomId;
    if (id == null) return;
    try {
      final status = await api.listenTogetherStatus();
      if (generation != _generation) return;
      if (!status.inRoom || (status.roomId != null && status.roomId != id)) {
        _absent++;
        if (ending || (_absent >= 2 && DateTime.now().difference(_enteredAt) > _grace)) {
          _exit();
        }
        return;
      }
      _absent = 0;
      _im.start(status.chatId, _me?.nickname ?? '');
      _setMembers(status.users);
      notifyListeners();
    } catch (_) {
      // 网络抖动时保留原状态，下次再刷。
    }
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_checkAccount);
    _exit();
    super.dispose();
  }
}
