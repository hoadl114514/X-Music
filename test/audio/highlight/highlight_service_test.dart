import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/audio/audio_cache.dart';
import 'package:netease_client/audio/highlight/audio_highlight_analyzer.dart';
import 'package:netease_client/audio/highlight/highlight_cache.dart';
import 'package:netease_client/audio/highlight/highlight_models.dart';
import 'package:netease_client/audio/highlight/highlight_service.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/data/track_cache.dart';
import 'package:netease_client/pages/now_playing/player_controls.dart';
import 'package:netease_client/pages/settings_page.dart';
import 'package:netease_client/state/player_controller.dart';
import 'package:netease_client/state/settings.dart';

import '../../support/fakes.dart';

class _FakeAudioBackend implements AudioFeatureBackend {
  final calls = <(String path, int taskId, int? maxBytes)>[];
  final cancelled = <int>[];
  bool shouldThrow = false;
  Future<AudioFeatureTrack?> Function(
    String path,
    int taskId,
    int? maxBytes,
    void Function(AudioFeatureTrack partial)? onProgress,
  )?
  handler;

  @override
  bool get isSupported => true;

  @override
  Future<AudioFeatureTrack?> extract(
    String filePath, {
    required int taskId,
    int? maxBytes,
    void Function(AudioFeatureTrack partial)? onProgress,
  }) async {
    calls.add((filePath, taskId, maxBytes));
    if (shouldThrow) throw StateError('decode failed');
    if (handler != null) return handler!(filePath, taskId, maxBytes, onProgress);
    const count = 480; // 120s @ 250ms
    final rms = Float32List(count);
    final flux = Float32List(count);
    final bass = Float32List(count);
    for (var i = 0; i < count; i++) {
      final inPeak = i >= 160 && i < 240; // 40s..60s
      rms[i] = inPeak ? 0.7 : 0.1;
      flux[i] = inPeak ? 0.6 : 0.05;
      bass[i] = inPeak ? 0.5 : 0.05;
    }
    return AudioFeatureTrack(
      frameDurationMs: 250,
      decodedDurationMs: 120000,
      rms: rms,
      flux: flux,
      bass: bass,
    );
  }

  @override
  Future<void> cancel(int taskId) async {
    cancelled.add(taskId);
  }
}

Lyrics _chorusLyrics() => const Lyrics(
  source: LyricSource.amll,
  wordSynced: true,
  lines: [
    LyricLine(
      start: Duration(seconds: 10),
      end: Duration(seconds: 20),
      words: [LyricWord('主歌段落', Duration(seconds: 10), Duration(seconds: 20))],
      songPart: 'Verse',
    ),
    LyricLine(
      start: Duration(seconds: 40),
      end: Duration(seconds: 50),
      words: [LyricWord('副歌第一句', Duration(seconds: 40), Duration(seconds: 50))],
      songPart: 'Chorus',
    ),
    LyricLine(
      start: Duration(seconds: 51),
      end: Duration(seconds: 62),
      words: [LyricWord('副歌第二句', Duration(seconds: 51), Duration(seconds: 62))],
      songPart: 'Chorus',
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HighlightCache', () {
    test('完整结果可读写，临时结果不持久化，损坏数据静默丢弃', () async {
      final data = DataCache();
      final cache = HighlightCache(data);
      const complete = HighlightResult(
        songId: '1',
        status: HighlightStatus.completed,
        segments: [
          HighlightSegment(
            start: Duration(seconds: 30),
            end: Duration(seconds: 55),
            source: HighlightSource.lyricTag,
            score: 0.9,
          ),
        ],
        complete: true,
      );
      await cache.writeLyrics('1', LyricSource.amll, 'fp1', complete);
      expect(await cache.readLyrics('1', LyricSource.amll, 'fp1'), complete);

      const provisional = HighlightResult(
        songId: '1',
        status: HighlightStatus.provisional,
        segments: [
          HighlightSegment(
            start: Duration(seconds: 10),
            end: Duration(seconds: 25),
            source: HighlightSource.audio,
            score: 0.7,
          ),
        ],
        complete: false,
      );
      await cache.writeAudio('1', 'afp1', provisional);
      expect(await cache.readAudio('1', 'afp1'), isNull);

      await data.store.write(HighlightCache.audioKey('1', 'corrupt'), '{bad json');
      expect(await cache.readAudio('1', 'corrupt'), isNull);
    });
  });

  group('HighlightService 与 AudioCache.completed', () {
    test('完整缓存转正事件触发离线音频分析，A->B->A 迟到任务被丢弃且旧任务被取消', () async {
      final dir = await Directory.systemTemp.createTemp('xmusic_hl_test_');
      addTearDown(() => dir.delete(recursive: true));

      final audioCache = AudioCache(directory: Future.value(dir), limit: () => 10 << 20);
      await audioCache.init();
      final backend = _FakeAudioBackend();
      final gateA1 = Completer<AudioFeatureTrack?>();
      backend.handler = (path, taskId, maxBytes, onProgress) {
        if (taskId == 1) return gateA1.future;
        return _FakeAudioBackend().extract(path, taskId: taskId);
      };

      final service = HighlightService(
        data: DataCache(),
        audioCache: audioCache,
        audioBackend: backend,
      );
      addTearDown(() {
        service.dispose();
        audioCache.dispose();
      });

      service.onSongChanged(songId: '10', generation: 1, duration: const Duration(seconds: 120));

      // 模拟 CacheSlot 写满并转正，触发 completed 事件。
      final slot = await audioCache.slot(
        '10',
        AudioQuality.exhigh,
        AudioQuality.exhigh,
        'https://x/10.mp3',
      );
      expect(slot, isNotNull);
      final part = slot!.partFile(16);
      await part.writeAsBytes(List.filled(16, 1), flush: true);
      await slot.completed(part, 16);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(backend.calls.length, 1);

      // 快速切歌 A(10) -> B(20) -> A(10)，代次递增，旧任务应被取消。
      service.onSongChanged(songId: '20', generation: 2, duration: const Duration(seconds: 120));
      expect(backend.cancelled, contains(1));
      service.onSongChanged(songId: '10', generation: 3, duration: const Duration(seconds: 120));

      // 旧任务迟到返回，不应污染当前代次 3。
      gateA1.complete(await _FakeAudioBackend().extract(slot.file.path, taskId: 99));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.current.segments, isEmpty);

      // 提交当前代次的本地文件，正常出结果。
      await service.submitAudioFile(
        songId: '10',
        generation: 3,
        file: slot.file,
        quality: AudioQuality.exhigh,
        songDuration: const Duration(seconds: 120),
      );
      expect(service.current.segments, isNotEmpty);
      expect(service.current.segments.first.source, HighlightSource.audio);
    });

    test('增量解码每定位到一处高潮即刻发布 provisional，不等待整首解码完成', () async {
      final dir = await Directory.systemTemp.createTemp('xmusic_hl_stream_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/55_exhigh_exhigh.mp3');
      await file.writeAsBytes(List.filled(64, 3), flush: true);

      AudioFeatureTrack makeTrack(int seconds, List<(int, int)> peaks) {
        final count = seconds * 4; // 250ms per frame
        final rms = Float32List(count);
        final flux = Float32List(count);
        final bass = Float32List(count);
        for (var i = 0; i < count; i++) {
          final sec = i / 4.0;
          final hot = peaks.any((p) => sec >= p.$1 && sec < p.$2);
          rms[i] = hot ? 0.78 : 0.08;
          flux[i] = hot ? 0.65 : 0.04;
          bass[i] = hot ? 0.55 : 0.04;
        }
        return AudioFeatureTrack(
          frameDurationMs: 250,
          decodedDurationMs: seconds * 1000,
          rms: rms,
          flux: flux,
          bass: bass,
        );
      }

      final finishGate = Completer<AudioFeatureTrack?>();
      void Function(AudioFeatureTrack)? capturedProgress;
      final backend = _FakeAudioBackend();
      backend.handler = (path, taskId, maxBytes, onProgress) {
        capturedProgress = onProgress;
        return finishGate.future;
      };

      final data = DataCache();
      final service = HighlightService(data: data, audioBackend: backend);
      addTearDown(service.dispose);

      final snapshots = <HighlightResult>[];
      service.addListener(() => snapshots.add(service.current));

      service.onSongChanged(songId: '55', generation: 1, duration: const Duration(seconds: 180));
      final future = service.submitAudioFile(
        songId: '55',
        generation: 1,
        file: file,
        quality: AudioQuality.exhigh,
        songDuration: const Duration(seconds: 180),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(capturedProgress, isNotNull);

      // 第一批解码到 70s，包含第一处高潮（35..55s）-> 立即发布 provisional。
      capturedProgress!(makeTrack(70, const [(35, 55)]));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(service.current.status, HighlightStatus.provisional);
      expect(service.current.complete, isFalse);
      expect(service.current.segments.length, 1);
      expect(service.current.segments.first.start.inSeconds, inInclusiveRange(30, 40));

      // 第二批解码到 145s，新增第二处高潮（105..125s）-> 立即更新为 2 段。
      capturedProgress!(makeTrack(145, const [(35, 55), (105, 125)]));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(service.current.status, HighlightStatus.provisional);
      expect(service.current.segments.length, 2);

      // 整首解码完成后转为 completed。
      finishGate.complete(makeTrack(180, const [(35, 55), (105, 125)]));
      await future;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(service.current.status, HighlightStatus.completed);
      expect(service.current.complete, isTrue);
      expect(service.current.segments.length, 2);
      expect(snapshots.any((r) => r.status == HighlightStatus.provisional), isTrue);
    });

    test('.part 检查点触发前缀增量分析并传入 readableBytes，且不写入持久化缓存', () async {
      final dir = await Directory.systemTemp.createTemp('xmusic_hl_part_');
      addTearDown(() => dir.delete(recursive: true));

      final audioCache = AudioCache(directory: Future.value(dir), limit: () => 10 << 20);
      await audioCache.init();
      final backend = _FakeAudioBackend();
      final data = DataCache();
      final service = HighlightService(
        data: data,
        audioCache: audioCache,
        audioBackend: backend,
      );
      addTearDown(() {
        service.dispose();
        audioCache.dispose();
      });

      service.onSongChanged(songId: '77', generation: 1, duration: const Duration(seconds: 120));
      final slot = await audioCache.slot(
        '77',
        AudioQuality.exhigh,
        AudioQuality.exhigh,
        'https://x/77.mp3',
      );
      final part = slot!.partFile(1024 * 1024);
      await part.writeAsBytes(List.filled(600 * 1024, 1), flush: true);

      slot.progressed(part, 1024 * 1024, 512 * 1024);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(backend.calls.length, 1);
      expect(backend.calls.first.$3, 512 * 1024);
      expect(service.current.status, HighlightStatus.provisional);
      expect(service.current.segments, isNotEmpty);
      expect(await data.store.usedBytes(), 0);
    });

    test('音频分析异常静默降级，保留已有歌词候选', () async {
      final dir = await Directory.systemTemp.createTemp('xmusic_hl_err_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/1_exhigh_exhigh.mp3');
      await file.writeAsBytes(List.filled(32, 2), flush: true);

      final backend = _FakeAudioBackend()..shouldThrow = true;
      final service = HighlightService(data: DataCache(), audioBackend: backend);
      addTearDown(service.dispose);

      service.onSongChanged(songId: '1', generation: 1, duration: const Duration(seconds: 120));
      await service.submitLyrics(
        songId: '1',
        generation: 1,
        lyrics: _chorusLyrics(),
        songDuration: const Duration(seconds: 120),
      );
      expect(service.current.segments.length, 1);

      await service.submitAudioFile(
        songId: '1',
        generation: 1,
        file: file,
        quality: AudioQuality.exhigh,
        songDuration: const Duration(seconds: 120),
      );
      // 出错后不抛异常，歌词候选依然存在。
      expect(service.current.segments.length, 1);
      expect(service.current.segments.first.source, HighlightSource.lyricTag);
    });
  });

  group('PlayerController 与 SeekBar 集成', () {
    testWidgets('高潮胶囊默认关闭，开启后显示且点击才 seek，试听坐标正确映射', (tester) async {
      final f = await fakeServices();
      addTearDown(f.services.dispose);
      final settings = f.services.settings;
      final backend = f.backend;
      final player = f.services.player;
      backend.lyricsMap[('1', LyricSource.netease)] = _chorusLyrics();
      // 歌曲 2 无歌词，无高潮。
      // 歌曲 3 是试听歌曲：试听 35..70s，歌词高潮 40..62s -> 映射后为 5..27s。
      backend.lyricsMap[('3', LyricSource.netease)] = _chorusLyrics();
      backend.trials['3'] = (start: const Duration(seconds: 35), end: const Duration(seconds: 70));

      expect(settings.showHighlightPill, isFalse);

      await tester.pumpWidget(
        AppScope(
          services: f.services,
          child: MaterialApp(
            home: Scaffold(
              body: PlayerScope(
                controller: player,
                child: PlayerTickScope(
                  controller: player,
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: SeekBar(center: HighlightPill()),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // 播放歌曲 1：默认关闭高潮胶囊时不显示按钮。
      await player.playQueue([
        song('1', seconds: 180),
        song('2', seconds: 180),
        song('3', seconds: 180),
      ]);
      await player.pause();
      await tester.pump(const Duration(milliseconds: 50));

      expect(player.position, Duration.zero);
      expect(player.highlightSegments.length, 1);
      expect(player.highlightSegments.first.start, const Duration(seconds: 40));
      expect(find.byTooltip('跳至高潮'), findsNothing);

      // 开启高潮胶囊后显示，点击才主动 seek 到 40s。
      settings.showHighlightPill = true;
      await tester.pump();
      expect(find.byTooltip('跳至高潮'), findsOneWidget);

      await tester.tap(find.byTooltip('跳至高潮'));
      await tester.pump();
      expect(player.position, const Duration(seconds: 40));

      // 切到无歌词的歌曲 2：不显示高潮胶囊。
      await player.jumpTo(1);
      await player.pause();
      await tester.pump(const Duration(milliseconds: 50));
      expect(player.highlightSegments, isEmpty);
      expect(find.byTooltip('跳至高潮'), findsNothing);

      // 切到试听歌曲 3：高潮区间 40..62s 映射到试听坐标系 5..27s。
      await player.jumpTo(2);
      await player.pause();
      await tester.pump(const Duration(milliseconds: 50));
      expect(player.highlightSegments.length, 1);
      expect(player.highlightSegments.first.start, const Duration(seconds: 5));
      expect(player.highlightSegments.first.end, const Duration(seconds: 27));
      await tester.tap(find.byTooltip('跳至高潮'));
      await tester.pump();
      expect(player.position, const Duration(seconds: 5));
    });

    testWidgets('主题设置包含高潮显示开关、跟随封面取色与自定义颜色选择', (tester) async {
      final f = await fakeServices();
      addTearDown(f.services.dispose);
      final settings = f.services.settings;

      // 跟随封面取色：根据歌曲封面主色生成高潮色。
      final coverBlue = AppSettings.resolveHighlightColor(
        null,
        palette: const [Color(0xFF222222), Color(0xFF1E88E5)],
        dark: true,
      );
      expect(HSLColor.fromColor(coverBlue).hue, inInclusiveRange(195, 225));
      expect(
        AppSettings.resolveHighlightColor(
          const Color(0xFFFF5500),
          palette: const [Color(0xFF1E88E5)],
          dark: true,
        ),
        const Color(0xFFFF5500),
      );

      await tester.pumpWidget(
        AppScope(
          services: f.services,
          child: const MaterialApp(
            home: Scaffold(body: ThemeSettingsPage()),
          ),
        ),
      );
      await tester.pump();

      // 自定义 Miuix 强调色。
      await tester.tap(find.byTooltip('自定义强调色'));
      await tester.pumpAndSettle();
      expect(find.text('自定义强调色'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '12AB34');
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(settings.miuixAccent, const Color(0xFF12AB34));

      // 滚到「高潮显示」区域并验证开关与自定义高潮颜色。
      await tester.scrollUntilVisible(find.text('高潮颜色'), 300);
      await tester.pumpAndSettle();
      expect(find.text('高潮显示'), findsOneWidget);
      expect(find.text('高潮段落显示'), findsOneWidget);
      expect(find.text('歌词高潮变色'), findsOneWidget);
      expect(find.text('高潮胶囊'), findsOneWidget);
      expect(settings.showHighlightPill, isFalse);

      await tester.tap(find.byTooltip('自定义高潮颜色'));
      await tester.pumpAndSettle();
      expect(find.text('自定义高潮颜色'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'FF5500');
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(settings.highlightColor, const Color(0xFFFF5500));

      // 切回跟随封面。
      await tester.tap(find.byTooltip('跟随封面'));
      await tester.pump();
      expect(settings.highlightColor, isNull);

      // 打开高潮胶囊开关。
      await tester.tap(find.text('高潮胶囊'));
      await tester.pump();
      expect(settings.showHighlightPill, isTrue);
    });
  });
}
