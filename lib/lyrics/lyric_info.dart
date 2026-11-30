import 'dart:convert';

import '../data/models.dart';

/// 把歌词编码成 LyricInfo 协议的 JSON（写入 Android `MediaMetadata` 的 `lyricInfo` 字段），
/// 供 ColorOS 锁屏岛等系统歌词组件直接读取，协议见 https://github.com/limczhh/LyricInfo 。
abstract final class LyricInfo {
  /// 写入 `MediaMetadata` / `MediaItem.extras` 时使用的键名。
  static const mediaMetadataKey = 'lyricInfo';

  static final _lineBreaks = RegExp(r'[\r\n]+');

  /// 编码 [song] 与 [lyrics] 为 `lyricInfo` JSON 字符串。
  ///
  /// - [lyrics] 为空（加载中或无歌词）时输出 `lyric: ""` 的最小载荷，让消费端及时清掉上一首的歌词。
  /// - [offset] 用于对齐系统媒体会话的播放进度（试听起点 + 歌词偏移，正值表示歌词提前）。
  /// - [dropBeforeOffset] 为 true 时跳过在 [offset] 之前已结束的行（试听片段用）。
  /// - 歌曲没有有效 id 时返回 null。
  static String? encode(
    Song song,
    Lyrics lyrics, {
    Duration offset = Duration.zero,
    bool dropBeforeOffset = false,
    ObsceneMask obsceneMask = ObsceneMask.off,
  }) {
    final songId = song.id.trim();
    if (songId.isEmpty) return null;

    final lyricLines = <String>[];
    final rawLines = <String>[];
    final translationLines = <String>[];
    final romaLines = <String>[];
    var hasWordTags = false;

    for (final line in lyrics.lines) {
      if (dropBeforeOffset && line.end <= offset) continue;
      final text = _clean(
        obsceneMask == ObsceneMask.off
            ? line.text
            : [for (final w in line.words) w.display(obsceneMask)].join(),
      );
      if (text.isEmpty) continue;

      final startMs = _shiftMs(line.start, offset);
      final stamp = _lrcTime(startMs);
      lyricLines.add('$stamp$text');

      if (lyrics.wordSynced) {
        final buf = StringBuffer(stamp);
        var lineHasWord = false;
        for (final w in line.words) {
          final piece = _cleanInline(
            obsceneMask == ObsceneMask.off ? w.text : w.display(obsceneMask),
          );
          if (piece.isEmpty) continue;
          if (piece.trim().isNotEmpty) {
            buf.write(_elrcTime(_shiftMs(w.start, offset)));
            lineHasWord = true;
          }
          buf.write(piece);
        }
        if (lineHasWord) {
          hasWordTags = true;
          rawLines.add(buf.toString());
        } else {
          rawLines.add('$stamp$text');
        }
      }

      if (line.translation case final t?) {
        final cleanT = _clean(t);
        if (cleanT.isNotEmpty) translationLines.add('$stamp$cleanT');
      }
      if (line.romaji case final r?) {
        final cleanR = _clean(r);
        if (cleanR.isNotEmpty) romaLines.add('$stamp$cleanR');
      }
    }

    final album = song.album.trim();
    final payload = <String, String>{
      'songName': song.title.trim(),
      'artist': song.artist.trim(),
      'lyric': lyricLines.join('\n'),
      'songId': songId,
      if (album.isNotEmpty) 'album': album,
      if (hasWordTags && rawLines.isNotEmpty) 'rawLyric': rawLines.join('\n'),
      if (translationLines.isNotEmpty) 'translation': translationLines.join('\n'),
      if (romaLines.isNotEmpty) 'roma': romaLines.join('\n'),
    };
    return jsonEncode(payload);
  }

  static int _shiftMs(Duration time, Duration offset) {
    final ms = (time - offset).inMilliseconds;
    return ms < 0 ? 0 : ms;
  }

  static String _clean(String text) => text.replaceAll(_lineBreaks, ' ').trim();

  static String _cleanInline(String text) => text.replaceAll(_lineBreaks, ' ');

  static String _formatClock(int ms) {
    final totalSec = ms ~/ 1000;
    final min = (totalSec ~/ 60).toString().padLeft(2, '0');
    final sec = (totalSec % 60).toString().padLeft(2, '0');
    final millis = (ms % 1000).toString().padLeft(3, '0');
    return '$min:$sec.$millis';
  }

  static String _lrcTime(int ms) => '[${_formatClock(ms)}]';
  static String _elrcTime(int ms) => '<${_formatClock(ms)}>';
}
