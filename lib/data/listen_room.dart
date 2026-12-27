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

class RoomMessage {
  RoomMessage(RoomData row) {
    final ext = decodeRoomMap(row['serverExt']);
    final rawBody = row['body'];
    final content = decodeRoomMap(rawBody);
    final image = row['avatarUrl'] ?? ext['avatarUrl'];
    avatar = image is String && image.startsWith('https://') ? image : null;
    final body = decodeRoomMap(row['imChatRoomMsgBody'] ?? ext['imChatRoomMsgBody']);
    time = roomNumber(row['sendTime'] ?? ext['serverSeq']);
    uid = roomNumber(row['sendUid'] ?? row['fromUserId'] ?? ext['userId']);
    name = '${row['nickname'] ?? ext['nickname'] ?? '听友'}';
    text = [
      body['mainStateText'],
      body['text'],
      body['msg'],
      content['msg'],
      content['text'],
      row['text'],
      if (content.isEmpty && rawBody is String && !rawBody.trimLeft().startsWith('{')) rawBody,
    ].whereType<String>().map((s) => s.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    id = '${ext['msgId'] ?? row['msgId'] ?? ext['serverSeq'] ?? '$uid-$time-$text'}';
  }
  late final String id;
  late final int uid;
  late final int time;
  late final String name;
  late final String text;
  late final String? avatar;
}

class MultiRoom {
  factory MultiRoom.follow(RoomData data) {
    final info = decodeRoomMap(data['roomInfo']);
    final song = roomMap(data['playingSong']);
    final creator = decodeRoomMap(data['roomCreator'] ?? info['creator']);
    final top = roomRows(data['topUsers'] ?? info['topUsers']);
    final synced = roomNumber(data['progressSyncTime'] ?? song['timestamp']);
    final elapsed = DateTime.now().millisecondsSinceEpoch - synced;
    // 时间戳可能来自缓存。只对近期的进度做延时补偿。
    final offset = elapsed >= 0 && elapsed < 600000 ? elapsed : 0;
    final current = roomNumber(song['songId'] ?? data['playingSongId']);
    final playing = song['playing'] != false && info['suspended'] != true;
    return MultiRoom({
      'roomInfo': info,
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
    creator = roomNumber(info['creatorId'] ?? snapshot['creatorId'] ?? snapshot['creatorUid']);
    closed =
        info['roomClosed'] == true || snapshot['roomClosed'] == true || data['roomClosed'] == true;
    final agg = roomMap(snapshot['multiLtRoomUserAgg'] ?? snapshot['roomUserList']);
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
          avatarUrl: (user['avatarUrl'] ?? user['avatar'])?.toString(),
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
  late final int creator;
  late final bool closed;
  late final List<SocialUser> users;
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

bool visibleInRoom(RoomData row, String id, int user, {String? chatId}) {
  final room = row['roomId'];
  if (room != null && '$room' != id && '$room' != chatId) return false;
  if (row['uniqueBizId'] != null && '${row['uniqueBizId']}' != id) return false;
  final ignore = row['ignoreUserIds'];
  final only = row['onlyCanSeeUserIds'];
  if (ignore is List<Object?> && ignore.map(roomNumber).contains(user)) return false;
  return only is! List<Object?> || only.isEmpty || only.map(roomNumber).contains(user);
}

/// 多人房和主理人房心跳返回 488：本账号已不在房间里（心跳超时、被移出或房间解散）。
const roomExpiredCode = 488;

/// 一次房间心跳的回执。
class RoomBeat {
  const RoomBeat({this.every, this.songId, this.closed = false});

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

  /// 服务端下发的心跳间隔；没下发时为 null，沿用当前间隔。
  final Duration? every;

  /// 房间当前在放的歌，心跳回执没带时为 null。
  final String? songId;
  final bool closed;
}

/// `heartBeatDuration` 的单位是秒（官方客户端乘 1000 后定时），限制在 1–60 秒。
Duration? heartbeatInterval(Object? seconds) {
  final value = seconds is num ? seconds : num.tryParse('${seconds ?? ''}');
  if (value == null || !value.isFinite || value <= 0) return null;
  return Duration(milliseconds: (value * 1000).round().clamp(1000, 60000));
}
