import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../data/models.dart';
import '../../data/track_cache.dart';
import 'highlight_models.dart';

/// 高潮分析结果缓存：复用 [DataCache]，并按 key 串行化写入，避免 [FileTrackStore] 同名 `.tmp` 并发冲突。
class HighlightCache {
  HighlightCache(this._data);

  final DataCache _data;

  /// key → 当前进行中的写操作，保证同 key 不会并发写同一个 `.tmp`。
  final _pendingWrites = <String, Future<void>>{};

  /// 歌词缓存 key：`highlight_lyrics_<songId>_<source>_<lyricFingerprint>`。
  static String lyricsKey(String songId, LyricSource? source, String fingerprint) =>
      'highlight_lyrics_${_safe(songId)}_${source?.name ?? 'none'}_${_safe(fingerprint)}';

  /// 音频缓存 key：`highlight_audio_<songId>_<resourceFingerprint>`。
  static String audioKey(String songId, String fingerprint) =>
      'highlight_audio_${_safe(songId)}_${_safe(fingerprint)}';

  /// 计算歌词内容指纹（覆盖起止时间、原文与段落标签，不含偏移量）。
  static String lyricFingerprint(Lyrics lyrics) {
    final buf = StringBuffer()
      ..write(lyrics.source?.name ?? '')
      ..write('|')
      ..write(lyrics.wordSynced ? 'w' : 'l')
      ..write('|');
    for (final line in lyrics.lines) {
      buf
        ..write(line.start.inMilliseconds)
        ..write(':')
        ..write(line.end.inMilliseconds)
        ..write(':')
        ..write(line.songPart ?? '')
        ..write(':')
        ..write(line.text)
        ..write('\n');
    }
    return _shortHash(buf.toString());
  }

  /// 计算本地完整音频资源的指纹（结合歌曲、音质、文件名、字节数与时长，不扫描整文件内容）。
  static String audioResourceFingerprint({
    required String songId,
    required String fileName,
    required int byteLength,
    Duration? duration,
    AudioQuality? quality,
  }) {
    final raw =
        '$songId|${quality?.level ?? ''}|$fileName|$byteLength|${duration?.inMilliseconds ?? 0}';
    return _shortHash(raw);
  }

  Future<HighlightResult?> readLyrics(
    String songId,
    LyricSource? source,
    String fingerprint,
  ) => _read(lyricsKey(songId, source, fingerprint), songId);

  Future<void> writeLyrics(
    String songId,
    LyricSource? source,
    String fingerprint,
    HighlightResult result,
  ) => _write(lyricsKey(songId, source, fingerprint), result);

  Future<HighlightResult?> readAudio(String songId, String fingerprint) =>
      _read(audioKey(songId, fingerprint), songId);

  Future<void> writeAudio(String songId, String fingerprint, HighlightResult result) =>
      _write(audioKey(songId, fingerprint), result);

  Future<HighlightResult?> _read(String key, String expectedSongId) async {
    try {
      final result = await _data.read(key, HighlightResult.fromJson);
      if (result == null) return null;
      if (result.songId != expectedSongId || !result.complete) return null;
      return result;
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, HighlightResult result) {
    // 第一版不持久化未完成的临时结果。
    if (!result.complete || result.status == HighlightStatus.provisional) {
      return Future.value();
    }
    final prev = _pendingWrites[key];
    late final Future<void> next;
    next = () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      try {
        await _data.write(key, result.toJson());
      } catch (_) {
        // 缓存写失败不影响播放和展示。
      } finally {
        if (identical(_pendingWrites[key], next)) {
          unawaited(_pendingWrites.remove(key));
        }
      }
    }();
    _pendingWrites[key] = next;
    return next;
  }

  static String _shortHash(String input) =>
      sha1.convert(utf8.encode(input)).toString().substring(0, 12);

  static String _safe(String value) => value.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
}
