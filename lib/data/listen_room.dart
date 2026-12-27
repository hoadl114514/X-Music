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
    title = '${song['title'] ?? song['name'] ?? '歌曲 $id'}';
    final names = song['artistName'] ?? song['artist'] ?? '';
    artist = names is List<Object?> ? names.join(' / ') : '$names';
    requester = '${row['nickname'] ?? ''}';
  }
  late final String id;
  late final String title;
  late final String artist;
  late final String requester;
}

class RoomMessage {
  RoomMessage(RoomData row) {
    final ext = decodeRoomMap(row['serverExt']);
    final body = decodeRoomMap(row['imChatRoomMsgBody'] ?? ext['imChatRoomMsgBody']);
    time = roomNumber(row['sendTime'] ?? ext['serverSeq']);
    uid = roomNumber(row['sendUid'] ?? ext['userId']);
    name = '${row['nickname'] ?? ext['nickname'] ?? '听友'}';
    text = '${body['mainStateText'] ?? body['text'] ?? body['msg'] ?? row['text'] ?? ''}';
    id = '${ext['msgId'] ?? row['msgId'] ?? ext['serverSeq'] ?? '$uid-$time-$text'}';
  }
  late final String id;
  late final int uid;
  late final int time;
  late final String name;
  late final String text;
}

class MultiRoom {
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
    version = roomNumber(play['version']);
    progress = Duration(milliseconds: roomNumber(play['playedTime']).clamp(0, 86400000));
  }
  late final String id;
  late final String chatId;
  late final int creator;
  late final bool closed;
  late final List<SocialUser> users;
  late final String songId;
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

bool visibleInRoom(RoomData row, String id, int user) {
  final room = row['roomId'];
  if (room != null && '$room' != id) return false;
  final ignore = row['ignoreUserIds'];
  final only = row['onlyCanSeeUserIds'];
  if (ignore is List<Object?> && ignore.map(roomNumber).contains(user)) return false;
  return only is! List<Object?> || only.isEmpty || only.map(roomNumber).contains(user);
}
