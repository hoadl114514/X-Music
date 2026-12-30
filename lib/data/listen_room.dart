import 'dart:convert';

import 'models.dart';

typedef RoomData = Map<Object?, Object?>;

RoomData roomMap(Object? value) => value is RoomData ? value : const {};
int roomNumber(Object? value) => int.tryParse('$value') ?? 0;
Iterable<RoomData> roomRows(Object? value) =>
    value is List<Object?> ? value.whereType<RoomData>() : const [];

class RoomTrack {
  RoomTrack(RoomData row) {
    final song = roomMap(row['songInfo'] ?? row['playSong'] ?? row['song'] ?? row);
    id = '${song['resourceId'] ?? song['songId'] ?? row['songId'] ?? ''}';
    title = '${song['title'] ?? song['songName'] ?? song['name'] ?? '歌曲 $id'}';
    final names = song['artistName'] ?? song['artistNames'] ?? song['artist'] ?? '';
    artist = names is List<Object?> ? names.join(' / ') : '$names';
    requester = '${row['nickname'] ?? roomMap(row['userInfo'])['nickname'] ?? ''}';
    final album = roomMap(song['album'] ?? song['al']);
    final image = song['coverUrl'] ?? song['picUrl'] ?? song['cover'] ?? album['picUrl'];
    cover = image is String && image.startsWith('http')
        ? image.replaceFirst(RegExp('^http:'), 'https:')
        : null;
  }
  late final String id;
  late final String? cover;
  late final String title;
  late final String artist;
  late final String requester;
}

/// 头像地址。网易云常给 http 地址，统一换成 https；不是网址时返回 null。
String? _avatar(Object? value) {
  if (value is! String) return null;
  final url = value.trim();
  if (url.startsWith('http://')) return 'https://${url.substring(7)}';
  return url.startsWith('https://') ? url : null;
}

class RoomMessage {
  RoomMessage(RoomData row) {
    final ext = decodeRoomMap(row['serverExt']);
    final rawBody = row['body'];
    final content = decodeRoomMap(rawBody);
    avatar = _avatar(row['avatarUrl']) ?? _avatar(ext['avatarUrl']);
    final rich = decodeRoomMap(row['imChatRoomMsgBody'] ?? ext['imChatRoomMsgBody']);
    time = roomNumber(row['sendTime'] ?? ext['serverSeq']);
    uid = roomNumber(row['sendUid'] ?? row['fromUserId'] ?? ext['userId']);
    name = '${row['nickname'] ?? ext['nickname'] ?? '听友'}';
    text = [
      rich['mainStateText'],
      rich['text'],
      rich['msg'],
      content['msg'],
      content['text'],
      // 分享的笔记只有正文，没有 msg。
      content['content'],
      row['text'],
      if (content.isEmpty && rawBody is String && !rawBody.trimLeft().startsWith('{')) rawBody,
    ].whereType<String>().map((s) => s.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    // 历史记录把被回复的消息放在 body 里，推送放在 serverExt 里。
    final refer = decodeRoomMap(content['referMsgInfo'] ?? ext['referInfo']);
    final referText = [
      decodeRoomMap(refer['imChatRoomMsgBody'])['text'],
      decodeRoomMap(refer['msgBody'])['msg'],
    ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).firstOrNull;
    if (referText != null) {
      final name = '${refer['nickname'] ?? '听友'}';
      quote = (uid: roomNumber(refer['sendUid']), name: name, text: referText);
    }
    id = '${ext['msgId'] ?? row['msgId'] ?? ext['serverSeq'] ?? '$uid-$time-$text'}';
  }

  /// 正文里有没有 @ 昵称为 [nickname] 的人。
  bool mentions(String nickname) =>
      nickname.isNotEmpty &&
      RegExp('@${RegExp.escape(nickname)}(?=\\s|\$|[「，。！？,.!?:：@])').hasMatch(text);

  late final String id;
  late final int uid;
  late final int time;
  late final String name;

  /// 服务端里的完整文字。
  late final String text;

  /// 显示用的正文，回复去掉开头的 `@昵称`。
  String get body {
    final start = '@${quote?.name} ';
    return quote != null && text.startsWith(start) ? text.substring(start.length).trim() : text;
  }

  /// 回复的是谁的哪句话，不是回复时为 null。
  ({int uid, String name, String text})? quote;
  late final String? avatar;
}

class MultiRoom {
  factory MultiRoom.follow(RoomData data) {
    final info = decodeRoomMap(data['roomInfo']);
    final song = roomMap(data['playingSong']);
    final creator = decodeRoomMap(data['roomCreator'] ?? info['creator']);
    final top = roomRows(data['topUsers'] ?? info['topUsers']);
    final synced = roomNumber(data['progressSyncTime'] ?? song['timestamp']);
    // 官方客户端用服务端的当前时间减去同步时间，本机时钟不准时也对得上。
    final server = roomNumber(data['currentTimestamp'] ?? song['currentTimestamp']);
    final elapsed = (server > 0 ? server : DateTime.now().millisecondsSinceEpoch) - synced;
    // 时间戳可能来自缓存。只对近期的进度做延时补偿。
    final offset = elapsed >= 0 && elapsed < 600000 ? elapsed : 0;
    final current = roomNumber(song['songId'] ?? data['playingSongId']);
    final playing = song['playing'] != false && info['suspended'] != true;
    return MultiRoom({
      'roomInfo': info,
      'roomPrivilege': data['roomPrivilege'] ?? info['roomPrivilege'],
      'imType': data['imType'] ?? info['imType'],
      'roomUsers': [
        if (creator.isNotEmpty) creator,
        ...top.where((u) => u['userId'] != creator['userId'] || creator.isEmpty),
      ],
      'roomPlaySongInfo': {
        'playSong': {'songId': current},
        'playedTime': roomNumber(song['progress'] ?? data['progress']) + (playing ? offset : 0),
        'playing': playing,
        'operateSeq': data['operateSeq'] ?? song['operateSeq'] ?? info['operateSeq'],
        'version': synced,
      },
    });
  }

  MultiRoom(RoomData data) {
    // 分享落地页、加入回执和状态接口的包装层不同。业务房间号有时
    // 位于快照上，内层 DTO 只包含云信聊天室号。
    final snapshot = roomMap(
      data['multiLtRoomSnapshot'] ??
          data['multiLtRoomInfo'] ??
          data['multiRoomInfo'] ??
          data['snapshot'] ??
          data['roomSnapshot'] ??
          data,
    );
    final info = roomMap(
      snapshot['multiRoomInfoDTO'] ?? snapshot['roomInfo'] ?? data['multiRoomInfoDTO'],
    );
    final im = roomMap(snapshot['imRoomInfo']);
    String first(List<Object?> options) => options
        .map((v) => v?.toString().trim() ?? '')
        .firstWhere((v) => v.isNotEmpty && v != '0', orElse: () => '');
    id = first([info['roomId'], snapshot['roomId'], data['roomId']]);
    chatId = first([
      info['chatRoomId'],
      info['chatroomId'],
      snapshot['chatRoomId'],
      im['roomId'],
      data['chatRoomId'],
    ]);
    session = first([
      decodeRoomMap(data['roomPrivilege'])['relatedUniqueId'],
      decodeRoomMap(info['roomPrivilege'])['relatedUniqueId'],
    ]);
    imType = first([info['imType'], snapshot['imType'], im['imType'], data['imType']])
        .toUpperCase();
    creator = roomNumber(info['creatorId'] ?? snapshot['creatorId'] ?? snapshot['creatorUid']);
    closed =
        info['roomClosed'] == true || snapshot['roomClosed'] == true || data['roomClosed'] == true;
    final agg = roomMap(snapshot['multiLtRoomUserAgg'] ?? snapshot['roomUserList']);
    online = roomNumber(
      agg['onlineNums'] ??
          decodeRoomMap(info['roomExt'])['curUserNums'] ??
          decodeRoomMap(data['roomExt'])['curUserNums'],
    );
    final members =
        agg['onlineUserInfos'] ??
        agg['userList'] ??
        agg['list'] ??
        snapshot['roomUsers'] ??
        info['roomUsers'] ??
        snapshot['roomUserList'];
    users = [
      for (final user in roomRows(members))
        SocialUser(
          userId: roomNumber(user['uid'] ?? user['userId']),
          nickname: '${user['nickname'] ?? '听友'}',
          avatarUrl: _avatar(user['avatarUrl']) ?? _avatar(user['avatar']),
        ),
    ];
    final play = roomMap(snapshot['roomPlaySongInfo'] ?? data['roomPlaySongInfo']);
    final song = roomMap(play['playSong']);
    songId = '${song['songId'] ?? ''}';
    playing = play['playing'] != false;
    sequence = play['operateSeq']?.toString() ?? '';
    version = roomNumber(play['version']);
    progress = Duration(milliseconds: roomNumber(play['playedTime']).clamp(0, 86400000));
  }
  late final String id;
  late final String chatId;

  /// 主理人房里服务端给本次入房分配的编号，心跳和退房都要带上。
  late final String session;
  late final int creator;
  late final bool closed;

  /// 聊天室消息的通道，例如 `SELFHOST`（不走云信推送）。快照没给时为空。
  late final String imType;
  late final List<SocialUser> users;

  /// 服务端给的在线人数，没给时为 0。[users] 往往只是其中一部分人。
  late final int online;
  late final String songId;
  late final bool playing;
  late final String sequence;
  late final int version;
  late final Duration progress;
}

RoomData decodeRoomMap(Object? value) {
  if (value is String) {
    try {
      return roomMap(jsonDecode(value));
    } on FormatException {
      return const {};
    }
  }
  return roomMap(value);
}

/// 回执的字段和值，给用户反馈入房问题用。去掉凭据、账号和设备信息，长内容截短。
String describeRoomData(Object? value, [int depth = 0]) {
  final private = RegExp('token|uid|user|device|creator|privilege|unique', caseSensitive: false);
  if (value is String && value.trimLeft().startsWith('{')) {
    final decoded = decodeRoomMap(value);
    if (decoded.isNotEmpty) return describeRoomData(decoded, depth);
  }
  if (value is RoomData) {
    if (depth >= 3) return '{…}';
    final fields = [
      for (final MapEntry(:key, :value) in value.entries)
        if (value != null)
          '$key: ${private.hasMatch('$key') ? '（已隐藏）' : describeRoomData(value, depth + 1)}',
    ];
    return '{${fields.join(', ')}}';
  }
  if (value is List<Object?>) return '[${value.length} 项]';
  final text = '$value';
  return text.length > 80 ? '${text.substring(0, 80)}…' : text;
}

/// [own] 是自己发的消息：官方客户端会把发送者放进 `ignoreUserIds`，免得推送重复，历史里仍要显示。
bool visibleInRoom(RoomData row, String id, int user, {String? chatId, bool own = false}) {
  final room = row['roomId'];
  if (room != null && '$room' != id && '$room' != chatId) return false;
  if (row['uniqueBizId'] != null && '${row['uniqueBizId']}' != id) return false;
  final ignore = row['ignoreUserIds'];
  final only = row['onlyCanSeeUserIds'];
  if (!own && ignore is List<Object?> && ignore.map(roomNumber).contains(user)) return false;
  return only is! List<Object?> || only.isEmpty || only.map(roomNumber).contains(user);
}

/// 多人房和主理人房心跳返回 488：房间已失效。入房编号不对时主理人房也返回它，
/// 所以要再查一次房间状态才能认定。
const roomExpiredCode = 488;

/// 主理人房心跳返回 487：账号已在另一台设备上接着听。
const roomTakenOverCode = 487;

/// 一次房间心跳的回执。
class RoomBeat {
  const RoomBeat({this.every, this.songId, this.sequence = 0, this.closed = false});

  /// 从心跳回执中读出下次心跳间隔、房间当前歌曲和是否已关闭。
  factory RoomBeat.parse(RoomData data) {
    final info = roomMap(data['roomInfoDTO'] ?? data['roomInfo']);
    final play = roomMap(data['roomPlaySongInfo']);
    final song = roomNumber(roomMap(play['playSong'])['songId'] ?? play['songId']);
    return RoomBeat(
      every: heartbeatInterval(data['heartBeatDuration'] ?? data['heartbeatDuration']),
      songId: song > 0 ? '$song' : null,
      closed: info['roomClosed'] == true || data['roomClosed'] == true,
    );
  }

  /// 主理人房心跳回执：`loopDuration` 是毫秒，正在放的歌在 `playSyncInfo` 里。
  factory RoomBeat.follow(RoomData data) {
    final info = decodeRoomMap(data['roomInfo']);
    final play = decodeRoomMap(data['playSyncInfo']);
    final song = roomNumber(decodeRoomMap(play['playingSong'])['songId']);
    final loop = roomNumber(data['loopDuration']);
    return RoomBeat(
      every: loop > 0 ? Duration(milliseconds: loop.clamp(1000, 120000)) : null,
      songId: song > 0 ? '$song' : null,
      sequence: roomNumber(play['operateSeq']),
      closed: followRoomClosed(info),
    );
  }

  /// 服务端下发的心跳间隔；没下发时为 null，沿用当前间隔。
  final Duration? every;

  /// 房间当前在放的歌，心跳回执没带时为 null。
  final String? songId;

  /// 主理人的操作序号，比本地的新说明有切歌、暂停或拖进度。
  final int sequence;
  final bool closed;
}

/// 主理人房是否已经结束。
bool followRoomClosed(RoomData info) =>
    info['roomEnd'] == true ||
    const {'CLOSING', 'CLOSED', 'EXPIRED', 'ENDED'}.contains(info['roomStatus']);

/// `heartBeatDuration` 的单位是秒（官方客户端乘 1000 后定时），限制在 1–60 秒。
Duration? heartbeatInterval(Object? seconds) {
  final value = seconds is num ? seconds : num.tryParse('${seconds ?? ''}');
  if (value == null || !value.isFinite || value <= 0) return null;
  return Duration(milliseconds: (value * 1000).round().clamp(1000, 60000));
}
