import 'dart:async';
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

typedef _ChunkListener = void Function(Float32List chunk, bool done, bool complete);

class HighlightService {
  HighlightService(this.cache);

  final DataCache? cache;
  static const _channel = MethodChannel('x_music/highlights');
  static bool _handlerInstalled = false;
  static int _nextStreamId = 0;
  static final _listeners = <int, _ChunkListener>{};

  static void _ensureHandler() {
    if (_handlerInstalled) return;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'onSpectrumChunk') return;
        final Object? args = call.arguments;
        if (args is! Map<Object?, Object?>) return;
        final id = args['id'];
        if (id is! int) return;
        final raw = args['data'];
        final chunk = switch (raw) {
          final Float32List list => list,
          final List<Object?> list => Float32List.fromList([
            for (final v in list)
              if (v is num) v.toDouble(),
          ]),
          _ => Float32List(0),
        };
        _listeners[id]?.call(chunk, args['done'] == true, args['complete'] == true);
      });
      _handlerInstalled = true;
    } catch (_) {
      // 未初始化 ServicesBinding 的纯 Dart 测试环境下跳过通道监听。
    }
  }

  /// 测试重置原生回调表。
  @visibleForTesting
  static void resetHandlerForTest() {
    _listeners.clear();
    _handlerInstalled = false;
  }

  int _generation = 0;
  bool _decoding = false;
  int? _streamId;

  bool get isStreaming => _streamId != null;

  Future<void> cancel() async {
    _generation++;
    final activeId = _streamId;
    _streamId = null;
    if (activeId != null) _listeners.remove(activeId);
    if (!_decoding && activeId == null) return;
    _decoding = false;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  /// 通知原生流式解码器当前 `.part` 已不再继续增长（或已写满），读完现有字节即可收尾。
  Future<void> finishStream() async {
    final activeId = _streamId;
    if (activeId == null) return;
    try {
      await _channel.invokeMethod<void>('endStream', {'id': activeId});
    } catch (_) {}
  }

  Future<List<Highlight>> lyrics(String id, int duration, Lyrics lyrics) async {
    if (lyrics.isEmpty || duration <= 0 || lyrics.lines.length > 1500) return const [];
    final hash = sha256.convert(utf8.encode(jsonEncode(lyrics.toJson())));
    return _cached('lyrics_${id}_${duration}_$hash', duration,
        () => compute(_detect, (lyrics, duration)));
  }

  /// 边下载边计算：监听原生端对 [partFile] 的追尾解码块，每攒够 8 秒新特征增量重算一次，
  /// 完整读完 [totalBytes] 后跑一遍全曲校准并写入缓存。
  Future<void> startStream({
    required String id,
    required int duration,
    required File partFile,
    required File finalFile,
    required int totalBytes,
    required void Function(List<Highlight> ranges, {required int bufferedMs, required bool isFinal})
        onUpdate,
    required VoidCallback onEnded,
  }) async {
    if (duration < 16000 || duration > 1200000 || totalBytes <= 0) {
      onEnded();
      return;
    }
    final songIdentity = 'audio_song_${id}_${duration}_$totalBytes';
    final cached = await _readCache(songIdentity, duration);
    if (cached != null) {
      onUpdate(cached, bufferedMs: duration, isFinal: true);
      onEnded();
      return;
    }

    _ensureHandler();
    final generation = ++_generation;
    final previousStream = _streamId;
    if (previousStream != null) _listeners.remove(previousStream);
    final streamId = ++_nextStreamId;
    _streamId = streamId;
    _decoding = true;

    var buffer = Float32List(featureStride * 256);
    var used = 0;
    var lastAnalyzedFrames = 0;
    var analyzing = false;
    var streamDone = false;
    var streamComplete = false;

    void cleanup() {
      _listeners.remove(streamId);
      if (_streamId == streamId) _streamId = null;
      if (generation == _generation) _decoding = false;
    }

    Future<void> pump() async {
      if (analyzing || generation != _generation) return;
      analyzing = true;
      try {
        while (generation == _generation) {
          final alignedFloats = used - (used % featureStride);
          final frames = alignedFloats ~/ featureStride;
          final finishing = streamDone;
          final complete = streamComplete;
          if (finishing) {
            // 全曲校准期间仍占用流式任务，避免缓存完成事件触发第二次解码。
            _listeners.remove(streamId);
            if (complete && frames >= 64 && (frames * 250 - duration).abs() <= 2500) {
              final snapshot = Float32List.fromList(buffer.sublist(0, frames * featureStride));
              final ranges = await compute(analyzeStructure, snapshot);
              if (generation != _generation) return;
              final visible = visibleHighlights(ranges, 0, duration);
              await _writeCache(songIdentity, visible);
              try {
                if (await finalFile.exists()) {
                  final identity = await _audioIdentity(id, duration, finalFile, totalBytes);
                  if (identity != null) await _writeCache(identity, visible);
                }
              } on FileSystemException {
                // 文件可能已被缓存淘汰，仍可使用本次分析结果。
              }
              if (generation != _generation) return;
              onUpdate(visible, bufferedMs: duration, isFinal: true);
            } else if (frames >= 96 && frames > lastAnalyzedFrames) {
              final snapshot = Float32List.fromList(buffer.sublist(0, frames * featureStride));
              lastAnalyzedFrames = frames;
              final ranges = await compute(analyzePartial, (snapshot, duration));
              if (generation != _generation) return;
              onUpdate(
                visibleHighlights(ranges, 0, duration),
                bufferedMs: frames * 250,
                isFinal: false,
              );
            }
            return;
          }
          if (frames < 96 || frames - lastAnalyzedFrames < 32) return;
          final snapshot = Float32List.fromList(buffer.sublist(0, frames * featureStride));
          lastAnalyzedFrames = frames;
          final ranges = await compute(analyzePartial, (snapshot, duration));
          if (generation != _generation) return;
          onUpdate(
            visibleHighlights(ranges, 0, duration),
            bufferedMs: frames * 250,
            isFinal: false,
          );
        }
      } finally {
        analyzing = false;
        if (streamDone) {
          cleanup();
          if (generation == _generation) onEnded();
        }
      }
    }

    _listeners[streamId] = (chunk, done, complete) {
      if (generation != _generation) {
        _listeners.remove(streamId);
        return;
      }
      if (chunk.isNotEmpty) {
        if (used + chunk.length > buffer.length) {
          var nextCap = buffer.length * 2;
          while (nextCap < used + chunk.length) {
            nextCap *= 2;
          }
          final grown = Float32List(nextCap)..setRange(0, used, buffer);
          buffer = grown;
        }
        buffer.setRange(used, used + chunk.length, chunk);
        used += chunk.length;
      }
      if (done) {
        streamDone = true;
        streamComplete = complete;
      }
      unawaited(pump());
    };

    try {
      await _channel.invokeMethod<void>('startStream', {
        'id': streamId,
        'partPath': partFile.path,
        'finalPath': finalFile.path,
        'total': totalBytes,
      });
    } catch (_) {
      cleanup();
      if (generation == _generation) onEnded();
    }
  }

  Future<String?> _audioIdentity(String id, int duration, File file, int? expected) async {
    final size = await file.length();
    if (size <= 0 || (expected != null && size != expected)) return null;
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
    final hash = sha256.convert([...utf8.encode(file.uri.pathSegments.last), ...bytes]);
    return 'audio_${id}_${duration}_${size}_$hash';
  }

  Future<List<Highlight>> audio(String id, int duration, File file, int? expected) async {
    final generation = _generation;
    if (duration < 16000 || duration > 1200000) return const [];
    final size = await file.length();
    final identity = await _audioIdentity(id, duration, file, expected);
    if (identity == null) return const [];
    final result = await _cached(identity, duration, () async {
      if (generation != _generation) return null;
      _decoding = true;
      try {
        final data = await _channel.invokeMethod<Float32List>('spectrum', file.path);
        if (generation != _generation || data == null || data.length % featureStride != 0 ||
            (data.length ~/ featureStride * 250 - duration).abs() > 2500 ||
            await file.length() != size) {
          return null;
        }
        final ranges = await compute(analyzeStructure, data);
        if (generation != _generation) return null;
        return visibleHighlights(ranges, 0, duration);
      } finally {
        if (generation == _generation) _decoding = false;
      }
    });
    if (result.isNotEmpty) {
      await _writeCache('audio_song_${id}_${duration}_$size', result);
    }
    return result;
  }

  Future<List<Highlight>?> _readCache(String identity, int duration) async {
    final key = 'highlight_v3_$identity';
    try {
      return await cache?.read<List<Highlight>>(key, (json) {
        if (json is! List) return null;
        final result = <Highlight>[];
        for (final row in json) {
          if (row case [final int s, final int e, final String source]
              when s >= 0 && e > s && e <= duration) {
            final evidence = Evidence.values.byName(source);
            if (evidence == Evidence.provisional) return null;
            result.add((start: s, end: e, source: evidence));
          } else {
            return null;
          }
        }
        return result;
      });
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String identity, List<Highlight> result) async {
    final key = 'highlight_v3_$identity';
    try {
      await cache?.write(key, [
        for (final h in result)
          if (h.source != Evidence.provisional) [h.start, h.end, h.source.name],
      ]);
    } catch (_) {}
  }

  Future<List<Highlight>> _cached(
    String identity,
    int duration,
    Future<List<Highlight>?> Function() run,
  ) async {
    final cached = await _readCache(identity, duration);
    if (cached != null) return cached;
    final result = await run();
    if (result == null) return const [];
    await _writeCache(identity, result);
    return result;
  }
}
