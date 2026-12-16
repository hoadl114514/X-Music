import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/audio_cache.dart';
import 'package:netease_client/audio/audio_energy.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/state/player_controller.dart';

import 'support/fakes.dart';

class _Cache extends AudioCache {
  _Cache() : super(directory: Future.value(null), limit: () => 0);
  Completer<CachedAudio?>? pending;
  int reads = 0;
  @override
  Future<CachedAudio?> best(String songId) async {
    reads++;
    if (pending case final gate?) return gate.future;
    return CachedAudio(File('$songId.mp3'), AudioQuality.standard);
  }

  void completeDuringLookup() {
    final gate = pending!;
    pending = null;
    notifyListeners();
    gate.complete(null);
  }
}

class _Extractor extends AudioEnergyExtractor {
  final calls = <String>[];
  @override
  Future<AudioEnergyProfile?> extract(String filePath, {int? bins}) async {
    calls.add(filePath);
    // Flat RMS means these ranges can only come from the structural analysis.
    final pitch = List<double>.filled(240 * 12, 0);
    for (var i = 0; i < 240; i++) {
      final active = i >= 40 && i < 80 || i >= 160 && i < 200;
      pitch[i * 12 + (active ? 2 + i % 4 : 0)] = 1;
    }
    return AudioEnergyProfile(
      duration: const Duration(seconds: 120),
      bins: List.filled(240, .5),
      chroma: pitch,
    );
  }
}

Lyrics _lyrics(LyricSource source, [String? tag]) => Lyrics(
  source: source,
  wordSynced: true,
  lines: [
    LyricLine(
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 4),
      songPart: tag,
      words: const [LyricWord('line', Duration(seconds: 1), Duration(seconds: 4))],
    ),
  ],
);

void main() {
  late PlayerController player;
  late _Cache cache;
  late _Extractor extractor;
  late FakeBackend backend;
  setUp(() async {
    cache = _Cache();
    extractor = _Extractor();
    backend = FakeBackend();
    player = PlayerController(
      engine: FakeEngine(),
      backend: backend,
      settings: await testSettings(),
      cache: cache,
      energy: extractor,
    );
  });
  tearDown(() {
    player.dispose();
    cache.dispose();
  });

  Future<void> play(Lyrics lyrics) async {
    backend.lyricsMap[('1', LyricSource.netease)] = lyrics;
    await player.playQueue([song('1', seconds: 120)], title: 'test');
    await player.pause();
    await Future<void>.delayed(Duration.zero);
  }

  void checkAudio() {
    expect(extractor.calls, ['1.mp3']);
    expect(player.chorusRanges.map((r) => (r.start.inSeconds, r.end.inSeconds)), [
      (20, 40),
      (80, 100),
    ]);
  }

  for (final entry in {
    '无歌词': Lyrics.empty,
    '网易云': _lyrics(LyricSource.netease),
    'QQ 即使带有段落名': _lyrics(LyricSource.qq, 'Chorus'),
    'AMLL 无段落': _lyrics(LyricSource.amll),
    'AMLL 只有导歌': _lyrics(LyricSource.amll, 'PreChorus'),
  }.entries) {
    test('${entry.key}走纯音频结构分析', () async {
      await play(entry.value);
      checkAudio();
    });
  }
  test('AMLL 明确标注时不调用提取器', () async {
    await play(_lyrics(LyricSource.amll, 'Chorus'));
    expect(extractor.calls, isEmpty);
    expect(player.chorusRanges.single.start.inSeconds, 1);
    backend.lyricsMap[('1', LyricSource.qq)] = _lyrics(LyricSource.qq);
    await player.setLyricSource(LyricSource.qq);
    await Future<void>.delayed(Duration.zero);
    checkAudio();
  });
  test('查询缓存时才写满文件也会触发一次分析', () async {
    cache.pending = Completer<CachedAudio?>();
    await play(Lyrics.empty);
    expect(cache.reads, 1);
    cache.completeDuringLookup();
    await Future<void>.delayed(Duration.zero);
    checkAudio();
  });
}
