import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/audio/highlight/analyzer.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/pages/now_playing/karaoke_text.dart';
import 'package:netease_client/pages/now_playing/lyrics_view.dart';
import 'package:netease_client/state/player_controller.dart';
import 'package:netease_client/widgets/motion.dart';
import 'package:netease_client/widgets/playback_track.dart';

import 'support/fakes.dart';

void main() {
  const gold = Color(0xffffb020);

  test('chorus is contained in the track and brightens up to the playhead', () async {
    for (final direction in TextDirection.values) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..translate(0, 4);
      PlaybackTrack(
        progress: 0.5,
        durationMs: 10000,
        ranges: const [(start: 2500, end: 7500, source: Evidence.chorus)],
        active: const Color(0xffff4081),
        inactive: const Color(0xff333333),
        highlight: gold,
        direction: direction,
      ).paint(canvas, const Size(100, 8));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 16);
      final pixels = (await image.toByteData())!;
      image.dispose();
      picture.dispose();
      int rgba(int x, int y) =>
          pixels.getUint32((y * 100 + (direction == TextDirection.ltr ? x : 99 - x)) * 4);
      expect(rgba(10, 8), 0xff4081ff);
      expect(rgba(40, 8), 0xffb020ff);
      expect(rgba(60, 8), inExclusiveRange(0x333333ff, 0xffb020ff));
      expect(rgba(90, 8), 0x333333ff);
      expect(rgba(40, 2), 0);
      expect(rgba(60, 13), 0);
    }
  });

  testWidgets('upcoming chorus, translation and romaji preview the tint before playback', (
    tester,
  ) async {
    final f = await fakeServices();
    final player = f.services.player;
    addTearDown(player.dispose);
    f.services.settings
      ..showHighlights = true
      ..highlightColor = gold;
    f.backend.lyricsMap[('1', LyricSource.netease)] = Lyrics(
      source: LyricSource.netease,
      wordSynced: true,
      lines: [
        for (final (i, line) in karaoke(lines: 5).lines.indexed)
          LyricLine(
            start: line.start,
            end: line.end,
            words: line.words,
            translation: line.translation,
            romaji: 'r$i',
            songPart: i >= 1 && i <= 3 ? 'Chorus' : 'Verse',
          ),
      ],
    );
    await tester.runAsync(() async {
      final ready = Completer<void>();
      player.addListener(() {
        if (player.highlights.isNotEmpty && !ready.isCompleted) ready.complete();
      });
      await player.playQueue([song('1')]);
      await player.pause();
      await ready.future.timeout(const Duration(seconds: 5));
    });
    await tester.pumpWidget(
      AppScope(
        services: f.services,
        child: PlayerScope(
          controller: player,
          child: const MaterialApp(home: Scaffold(body: LyricsView(fontSize: 20))),
        ),
      ),
    );
    int rgb(Color color) => color.withValues(alpha: 1).toARGB32();
    final lines = tester.widgetList<KaraokeText>(find.byType(KaraokeText)).toList();
    expect(player.inHighlight, isFalse);
    expect(rgb(lines.first.color), rgb(Colors.white));
    expect(rgb(lines.last.color), rgb(Colors.white));
    for (final i in [1, 2, 3]) {
      expect(rgb(lines[i].color), rgb(gold));
      expect(lines[i].color.a, inExclusiveRange(0, 1));
      for (final label in ['第$i行翻译', 'r$i']) {
        expect(rgb(tester.widget<Text>(find.text(label)).style!.color!), rgb(gold));
      }
    }
    f.services.settings.highlightLyrics = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      rgb(tester.widget<KaraokeText>(find.byType(KaraokeText).at(1)).color),
      rgb(Colors.white),
    );
  });

  testWidgets('play icon morphs between states and respects reduced motion', (tester) async {
    Future<void> show(bool playing, {bool still = false}) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PlaybackIcon(playing: playing, color: Colors.white),
        ),
      ),
    );
    double progress() => tester.widget<AnimatedIcon>(find.byType(AnimatedIcon)).progress.value;
    await show(false);
    expect(progress(), 0);
    await show(true);
    await tester.pump(Durations.medium1 ~/ 2);
    expect(progress(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(progress(), 1);
    await show(false, still: true);
    await tester.pump();
    expect(progress(), 0);
  });
}
