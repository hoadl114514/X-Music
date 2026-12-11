import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/data/song_export.dart';

Song _song(String title, String artist, [List<ArtistRef> artists = const []]) => Song(
  id: '1',
  title: title,
  artist: artist,
  album: '',
  duration: Duration.zero,
  artists: artists,
);

void main() {
  test('每行是「歌曲名 歌手1/歌手2」', () {
    final songs = [
      _song('晴天', '周杰伦', const [ArtistRef('6452', '周杰伦')]),
      _song('Something Just Like This', 'The Chainsmokers / Coldplay', const [
        ArtistRef('1', 'The Chainsmokers'),
        ArtistRef('2', 'Coldplay'),
      ]),
      _song('无名', 'A / B'),
      _song('纯音乐\n第二行', ''),
    ];
    expect(
      songExportText(songs),
      '晴天 周杰伦\nSomething Just Like This The Chainsmokers/Coldplay\n无名 A/B\n纯音乐 第二行\n',
    );
  });

  test('文件名去掉非法字符', () {
    expect(exportFileName('a/b:c?_20261209'), 'a_b_c__20261209.txt');
    expect(exportFileName('...'), 'songs.txt');
  });
}
