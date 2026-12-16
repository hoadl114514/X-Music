import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/audio_energy.dart';
import 'package:netease_client/audio/song_structure.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/chorus_analyzer.dart';

Duration sec(int s) => Duration(seconds: s);
ChorusRange section(int start, int end) => ChorusRange(start: sec(start), end: sec(end));
bool refrain(int i) => i >= 40 && i < 80 || i >= 160 && i < 200;

void main() {
  test('等响度下仍能识别两次音色相同的副歌，忽略更响的孤立过门', () {
    final energy = AudioEnergyProfile(
      duration: sec(120),
      bins: List.generate(240, (i) => i >= 110 && i < 130 ? .85 : .5),
      bands: List.generate(240, (i) => refrain(i) ? [.25, .9, .8] : [.7, .25, .15]),
    );
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: energy), [
      section(20, 40),
      section(80, 100),
    ]);
  });

  AudioEnergyProfile tonal({bool different = false, bool loud = false}) {
    final chroma = List<double>.filled(240 * 12, 0);
    for (var i = 0; i < 240; i++) {
      final note = refrain(i) ? (different && i >= 160 ? 7 : 2) + (i % 4) : 0;
      chroma[i * 12 + note] = 1;
    }
    return AudioEnergyProfile(
      duration: sec(120),
      bins: List.generate(240, (i) => loud && refrain(i) ? .94 : .4),
      chroma: chroma,
    );
  }

  test('响度相同的重复音型能在缓存往返后保留边界', () {
    final e = AudioEnergyProfile.fromJson(tonal().toJson())!;
    expect(e.hasChroma, isTrue);
    expect(SongStructure.boundaries(e), [0, 40, 80, 160, 200, 240]);
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: e), [
      section(20, 40),
      section(80, 100),
    ]);
  });

  test('两个响度相同但旋律不同的段落不能仅凭音量判为重复副歌', () {
    final e = tonal(different: true, loud: true);
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: e), isEmpty);
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: e, apiRanges: [section(20, 40)]), [
      section(20, 40),
    ]);
  });

  test('无变化时不造段，旧缓存和错误长度的音级数据都可回退', () {
    final raw = tonal().toJson();
    for (final c in [
      null,
      [1, 2],
    ]) {
      raw['c'] = c;
      final e = AudioEnergyProfile.fromJson(raw)!;
      expect(e.hasChroma, isFalse);
      expect(SongStructure.boundaries(e), [0, 240]);
      expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: e), isEmpty);
    }
  });

  test('渐强段的第一次起跳在副歌前，持续高能入口才是边界', () {
    final ramp = AudioEnergyProfile(
      duration: sec(60),
      bins: List.generate(120, (i) {
        if (i >= 40 && i < 80) return .95;
        if (i >= 34 && i < 40) return .64;
        return .18;
      }),
    );
    expect(SongStructure.boundaries(ramp), [0, 40, 80, 120]);
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: ramp), [section(20, 40)]);
  });
}
