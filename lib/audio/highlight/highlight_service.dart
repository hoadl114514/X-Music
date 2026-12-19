import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/models.dart';
import '../../data/track_cache.dart';
import 'analyzer.dart';
import 'structure.dart';

List<Highlight> _detect((Lyrics, int) input) => analyzeLyrics(input.$1, input.$2);

List<Highlight> _structure((Float32List, List<({int start, int end})>) input) =>
    analyzeStructure(input.$1, input.$2);

class HighlightService {
  HighlightService(this.cache);

  final DataCache? cache;
  static const _channel = MethodChannel('x_music/highlights');
  int _generation = 0;

  Future<void> cancel() async {
    _generation++;
    if (!_decoding) return;
    _decoding = false;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  bool _decoding = false;

  Future<List<Highlight>> lyrics(String id, int duration, Lyrics lyrics) async {
    if (lyrics.isEmpty || duration <= 0 || lyrics.lines.length > 1500) return const [];
    final hash = sha256.convert(utf8.encode(jsonEncode(lyrics.toJson())));
    return _cached('lyrics_${id}_${duration}_$hash', duration,
        () => compute(_detect, (lyrics, duration)));
  }

  /// [lyrics] 用来给歌词里重复的行加分；换歌词不会重新分析已缓存的结果。
  Future<List<Highlight>> audio(String id, int duration, File file, int? expected,
      [Lyrics lyrics = Lyrics.empty]) async {
    final generation = _generation;
    if (duration < 16000 || duration > 1200000) return const [];
    final size = await file.length();
    if (size <= 0 || (expected != null && size != expected)) return const [];
    // 缓存命中会更新 mtime，取文件头尾做指纹。
    final handle = await file.open();
    final bytes = <int>[];
    try {
      bytes.addAll(await handle.read(4096));
      if (size > 4096) {
        await handle.setPosition(size - 4096);
        bytes.addAll(await handle.read(4096));
      }
    } finally {
      await handle.close();
    }
    final repeated = lyrics.lines.length > 1500
        ? const <({int start, int end})>[]
        : repeatedLyricLines([
            for (final l in lyrics.lines) (start: l.start.inMilliseconds, text: l.text),
          ]);
    final hash = sha256.convert([
      ...utf8.encode(file.uri.pathSegments.last),
      ...bytes,
      ...utf8.encode(jsonEncode([for (final r in repeated) [r.start, r.end]])),
    ]);
    return _cached('audio_${id}_${duration}_${size}_$hash', duration, () async {
      if (generation != _generation) return null;
      _decoding = true;
      try {
        final data = await _channel.invokeMethod<Float32List>('spectrum', file.path);
        if (generation != _generation || data == null || data.length % featureStride != 0 ||
            (data.length ~/ featureStride * 250 - duration).abs() > 2500 || await file.length() != size) {
          return null;
        }
        final ranges = await compute(_structure, (data, repeated));
        if (generation != _generation) return null;
        return visibleHighlights(ranges, 0, duration);
      } finally {
        if (generation == _generation) _decoding = false;
      }
    });
  }

  Future<List<Highlight>> _cached(String identity, int duration,
      Future<List<Highlight>?> Function() run) async {
    final key = 'highlight_v5_$identity';
    try {
      final cached = await cache?.read<List<Highlight>>(key, (json) {
        if (json is! List) return null;
        final result = <Highlight>[];
        for (final row in json) {
          if (row case [final int s, final int e, final String source] when s >= 0 && e > s && e <= duration) {
            result.add((start: s, end: e, source: Evidence.values.byName(source)));
          } else {
            return null;
          }
        }
        return result;
      });
      if (cached != null) return cached;
    } catch (_) {}
    final result = await run();
    if (result == null) return const [];
    try {
      await cache?.write(key, [for (final h in result) [h.start, h.end, h.source.name]]);
    } catch (_) {}
    return result;
  }
}
