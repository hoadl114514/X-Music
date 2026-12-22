import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/audio_cache.dart';
import 'package:netease_client/audio/highlight/analyzer.dart';
import 'package:netease_client/audio/highlight/highlight_service.dart';
import 'package:netease_client/audio/highlight/structure.dart';
import 'package:netease_client/data/track_cache.dart';
import 'package:netease_client/state/player_controller.dart';

import '../../support/fakes.dart';

Float32List _syntheticSpectrum() {
  final full = Float32List(400 * featureStride);
  for (var i = 0; i < 400; i++) {
    final offset = i * featureStride;
    final inChorus1 = i >= 80 && i < 160;
    final inChorus2 = i >= 240 && i < 320;
    if (inChorus1 || inChorus2) {
      full[offset] = 0.16;
      final note = 18 + (i % 4) * 3;
      full[offset + note] = 0.4;
    } else if (i < 80) {
      full[offset] = 0.015;
      full[offset + 2] = 0.15;
    } else {
      full[offset] = 0.015;
      full[offset + 6] = 0.15;
    }
  }
  return full;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('x_music/highlights');
  const codec = StandardMethodCodec();

  Future<void> pushChunk({
    required int id,
    required Float32List data,
    required bool done,
    required bool complete,
  }) async {
    final encoded = codec.encodeMethodCall(
      MethodCall('onSpectrumChunk', {
        'id': id,
        'data': data,
        'done': done,
        'complete': complete,
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      encoded,
      (_) {},
    );
  }

  test('streams highlights progressively during download without double decoding on completion', () async {
    HighlightService.resetHandlerForTest();
    final dir = await Directory.systemTemp.createTemp('streaming_highlight_test');
    final engine = FakeEngine();
    final backend = FakeBackend();
    final settings = await testSettings();
    final dataCache = DataCache();
    final cache = AudioCache(directory: Future.value(dir), limit: () => 1 << 30);
    final player = PlayerController(
      engine: engine,
      backend: backend,
      settings: settings,
      cache: cache,
      data: dataCache,
      retryDelays: const [Duration(milliseconds: 1)],
    );

    final calls = <String>[];
    final started = Completer<int>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        calls.add(call.method);
        if (call.method == 'startStream') {
          final Object? args = call.arguments;
          if (args is Map<Object?, Object?> && args['id'] is int && !started.isCompleted) {
            started.complete(args['id'] as int);
          }
        }
        return null;
      },
    );

    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      player.dispose();
      cache.dispose();
      await dir.delete(recursive: true);
    });

    await player.playQueue([song('1', seconds: 100)]);
    await pumpEventQueue();
    final slot = engine.cacheSlots.single!;
    const totalBytes = 200 * 1024;
    slot.started(totalBytes);
    final part = slot.partFile(totalBytes);
    await part.writeAsBytes(List<int>.filled(80 * 1024, 7));
    slot.reportProgress(part, totalBytes, 80 * 1024, active: true);

    final streamId = await started.future.timeout(const Duration(seconds: 5));
    final full = _syntheticSpectrum();

    // 先推前 48 秒与 56 秒两块：首段预估高潮在下载中途实时上屏。
    final firstUpdate = Completer<void>();
    void onFirst() {
      if (player.highlights.isNotEmpty && !firstUpdate.isCompleted) firstUpdate.complete();
    }

    player.addListener(onFirst);
    await pushChunk(
      id: streamId,
      data: Float32List.fromList(full.sublist(0, 192 * featureStride)),
      done: false,
      complete: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await pushChunk(
      id: streamId,
      data: Float32List.fromList(full.sublist(192 * featureStride, 224 * featureStride)),
      done: false,
      complete: false,
    );
    await firstUpdate.future.timeout(const Duration(seconds: 5));
    player.removeListener(onFirst);

    expect(player.highlights, hasLength(1));
    expect(player.highlights.single.source, Evidence.provisional);
    expect(player.highlights.single.start, closeTo(20000, 1000));

    // 下载完成：流式解码推完末尾并升级为正式结果，不触发第二次全文件 spectrum 解码。
    await part.writeAsBytes(List<int>.filled(totalBytes, 7));
    await slot.completed(part, totalBytes);

    final finalUpdate = Completer<void>();
    void onFinal() {
      if (player.highlights.length == 2 &&
          player.highlights.every((h) => h.source == Evidence.audio) &&
          !finalUpdate.isCompleted) {
        finalUpdate.complete();
      }
    }

    player.addListener(onFinal);
    await pushChunk(
      id: streamId,
      data: Float32List.fromList(full.sublist(224 * featureStride)),
      done: true,
      complete: true,
    );
    await finalUpdate.future.timeout(const Duration(seconds: 5));
    player.removeListener(onFinal);

    expect(player.highlights, hasLength(2));
    expect(player.highlights.every((h) => h.source == Evidence.audio), isTrue);
    expect(calls.where((m) => m == 'spectrum'), isEmpty);
  });
}
