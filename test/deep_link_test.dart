import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/app/deep_link.dart';

void main() {
  group('parseAppLink', () {
    test('parses song links across web, mobile, path, scheme and share text', () {
      for (final input in [
        'https://music.163.com/#/song?id=186016',
        'https://music.163.com/song?id=186016&userid=1',
        'https://y.music.163.com/m/song?id=186016',
        'https://music.163.com/song/186016',
        'orpheus://song/186016',
        '分享周杰伦的单曲《晴天》 https://y.music.163.com/m/song?id=186016 (@网易云音乐)',
      ]) {
        final parsed = parseAppLink(input);
        expect(parsed, isA<SongLink>(), reason: input);
        expect((parsed! as SongLink).id, '186016', reason: input);
      }
    });

    test('parses playlist links', () {
      for (final input in [
        'https://music.163.com/playlist?id=24381616',
        'https://music.163.com/#/playlist?id=24381616',
        'https://music.163.com/my/m/music/playlist?id=24381616',
        'https://y.music.163.com/m/playlist?id=24381616',
        'orpheus://playlist/24381616',
      ]) {
        final parsed = parseAppLink(input);
        expect(parsed, isA<PlaylistLink>(), reason: input);
        expect((parsed! as PlaylistLink).id, '24381616', reason: input);
      }
    });

    test('parses album, artist and user links', () {
      final album = parseAppLink('https://music.163.com/#/album?id=18918');
      expect(album, isA<AlbumLink>());
      expect((album! as AlbumLink).id, '18918');

      final artist = parseAppLink('https://y.music.163.com/m/artist?id=6452');
      expect(artist, isA<ArtistLink>());
      expect((artist! as ArtistLink).id, '6452');

      final user = parseAppLink('https://music.163.com/#/user/home?id=32953014');
      expect(user, isA<UserLink>());
      expect((user! as UserLink).id, 32953014);

      final userScheme = parseAppLink('orpheus://user/32953014');
      expect(userScheme, isA<UserLink>());
      expect((userScheme! as UserLink).id, 32953014);
    });

    test('prioritizes listen-together link even when songId is present', () {
      const url =
          'https://st.music.163.com/listen-together/share/?songId=186016&roomId=room42&inviterId=1001';
      final parsed = parseAppLink(url);
      expect(parsed, isA<ListenTogetherLink>());
      final link = parsed! as ListenTogetherLink;
      expect(link.roomId, 'room42');
      expect(link.inviterId, '1001');
    });

    test('returns null for unsupported links', () {
      expect(parseAppLink('https://example.com/song?id=123'), isNull);
      expect(parseAppLink('https://music.163.com/'), isNull);
      expect(parseAppLink('not a url'), isNull);
    });
  });

  group('short links', () {
    test('detects 163cn.tv and 163cn.link', () {
      expect(isShortShareLink('https://163cn.tv/abcXYZ'), isTrue);
      expect(isShortShareLink('http://163cn.link/abcXYZ'), isTrue);
      expect(isShortShareLink('https://music.163.com/#/song?id=1'), isFalse);
    });

    test('resolveShortLink follows redirect to target URL', () async {
      final client = MockClient((req) async {
        if (req.url.host == '163cn.tv') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://y.music.163.com/m/song?id=186016'},
          );
        }
        return http.Response('', 200);
      });
      final resolved = await resolveShortLink('https://163cn.tv/abcXYZ', client: client);
      expect(resolved, 'https://y.music.163.com/m/song?id=186016');
      final parsed = parseAppLink(resolved!);
      expect(parsed, isA<SongLink>());
      expect((parsed! as SongLink).id, '186016');
    });
  });
}
