import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api/netease_api.dart';
import '../data/models.dart';
import '../pages/library/playlist_page.dart';
import '../pages/listen_together_page.dart';
import '../pages/login_page.dart';
import '../pages/music/nav.dart';
import '../pages/now_playing/now_playing_page.dart';
import '../state/account_controller.dart';
import '../state/listen_together.dart';
import '../state/player_controller.dart';
import 'app.dart';

/// 应用支持的外部链接目标：单曲、歌单、专辑、歌手、用户主页和一起听房间。
sealed class AppLink {
  const AppLink();
}

final class SongLink extends AppLink {
  const SongLink(this.id);
  final String id;
}

final class PlaylistLink extends AppLink {
  const PlaylistLink(this.id);
  final String id;
}

final class AlbumLink extends AppLink {
  const AlbumLink(this.id);
  final String id;
}

final class ArtistLink extends AppLink {
  const ArtistLink(this.id);
  final String id;
}

final class UserLink extends AppLink {
  const UserLink(this.id);
  final int id;
}

final class ListenTogetherLink extends AppLink {
  const ListenTogetherLink(this.rawUrl, {required this.roomId, required this.inviterId});
  final String rawUrl;
  final String roomId;
  final String inviterId;
}

const _shortHosts = {'163cn.tv', '163cn.link'};
const _webHosts = {'music.163.com', 'y.music.163.com', 'st.music.163.com'};
final _urlPattern = RegExp(r'(?:https?|orpheus)://[^\s]+', caseSensitive: false);
final _trailingPunctuation = RegExp(r'''[.,;:!?)'"）】》]+$''');
final _digitsOnly = RegExp(r'^\d+$');

/// 从整段分享文案或裸链接里抽出第一个 URL。
String? extractAppUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final match = _urlPattern.firstMatch(trimmed);
  final url = (match?.group(0) ?? trimmed).replaceFirst(_trailingPunctuation, '');
  return url.isEmpty ? null : url;
}

/// 是否为网易云短链（如 `https://163cn.tv/xxxx`），需要先跟随重定向再解析目标。
bool isShortShareLink(String raw) {
  final url = extractAppUrl(raw);
  if (url == null) return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && _shortHosts.contains(uri.host.toLowerCase());
}

/// 跟随短链的 3xx 重定向（最多 5 跳），拿到真正的网易云目标链接。
Future<String?> resolveShortLink(String raw, {http.Client? client}) async {
  final initial = extractAppUrl(raw);
  if (initial == null) return null;
  final parsed = Uri.tryParse(initial);
  if (parsed == null) return null;
  var current = parsed;
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    for (var i = 0; i < 5; i++) {
      final req = http.Request('GET', current)
        ..followRedirects = false
        ..headers['user-agent'] = 'Mozilla/5.0';
      final res = await httpClient.send(req).timeout(const Duration(seconds: 6));
      await res.stream.drain<void>();
      final loc = res.headers['location'];
      if (res.statusCode >= 300 && res.statusCode < 400 && loc != null && loc.isNotEmpty) {
        current = current.resolve(loc);
        if (!isShortShareLink(current.toString())) return current.toString();
        continue;
      }
      return current.toString();
    }
    return current.toString();
  } catch (_) {
    return null;
  } finally {
    if (ownClient) httpClient.close();
  }
}

/// 解析网易云音乐链接（支持网页版 `#/`、移动版 `y.music.163.com`、一起听和 `orpheus://`）。
AppLink? parseAppLink(String raw) {
  final url = extractAppUrl(raw);
  if (url == null) return null;

  // 一起听链接里也会带 songId，必须优先识别。
  final listen = ListenTogether.parseLink(url);
  if (listen != null) {
    return ListenTogetherLink(url, roomId: listen.roomId, inviterId: listen.inviterId);
  }

  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();

  if (scheme == 'orpheus') {
    return _parseTypedTarget(
      segments: [if (host.isNotEmpty) host, ...uri.pathSegments],
      params: uri.queryParameters,
    );
  }

  if ((scheme != 'http' && scheme != 'https') || !_webHosts.contains(host)) {
    return null;
  }

  // 网易云 PC 网页版链接把真正路径放在 fragment 里，例如 `/#/song?id=186016`。
  final frag = uri.fragment.trim();
  if (frag.isNotEmpty) {
    final fragUri = Uri.tryParse(frag.startsWith('/') ? frag : '/$frag');
    if (fragUri != null) {
      final parsed = _parseTypedTarget(
        segments: fragUri.pathSegments,
        params: {...uri.queryParameters, ...fragUri.queryParameters},
      );
      if (parsed != null) return parsed;
    }
  }

  return _parseTypedTarget(segments: uri.pathSegments, params: uri.queryParameters);
}

AppLink? _parseTypedTarget({
  required List<String> segments,
  required Map<String, String> params,
}) {
  final clean = [for (final s in segments) if (s.isNotEmpty) s.toLowerCase()];
  if (clean.isEmpty) return null;

  String? idFor(int keywordIndex) {
    final fromQuery = params['id']?.trim();
    if (fromQuery != null && _digitsOnly.hasMatch(fromQuery)) return fromQuery;
    if (keywordIndex + 1 < clean.length && _digitsOnly.hasMatch(clean[keywordIndex + 1])) {
      return clean[keywordIndex + 1];
    }
    return null;
  }

  for (var i = 0; i < clean.length; i++) {
    switch (clean[i]) {
      case 'song':
        final id = idFor(i);
        if (id != null) return SongLink(id);
      case 'playlist':
        final id = idFor(i);
        if (id != null) return PlaylistLink(id);
      case 'album':
        final id = idFor(i);
        if (id != null) return AlbumLink(id);
      case 'artist':
        final id = idFor(i);
        if (id != null) return ArtistLink(id);
      case 'user':
        final id = idFor(i);
        final parsed = id == null ? null : int.tryParse(id);
        if (parsed != null && parsed > 0) return UserLink(parsed);
    }
  }
  return null;
}

/// 在应用内打开解析出的外部链接。
Future<void> openAppLink(BuildContext context, String raw) async {
  var target = raw;
  if (isShortShareLink(target)) {
    final resolved = await resolveShortLink(target);
    if (!context.mounted) return;
    if (resolved == null) {
      AppScope.toast('短链解析失败，请稍后重试');
      return;
    }
    target = resolved;
  }

  final link = parseAppLink(target);
  if (link == null) {
    AppScope.toast('暂不支持打开该链接');
    return;
  }

  final services = AppScope.of(context);
  try {
    switch (link) {
      case SongLink(:final id):
        final songs = await services.api.songDetails([id]);
        if (!context.mounted) return;
        if (songs.isEmpty) {
          AppScope.toast('未找到该歌曲');
          return;
        }
        final song = songs.first;
        unawaited(PlayerScope.read(context).playQueue([song], title: song.title));
        await openNowPlaying(context);
      case PlaylistLink(:final id):
        final detail = await services.api.playlistDetail(id);
        if (!context.mounted) return;
        await SubPage.push(context, PlaylistPage(playlist: detail.playlist));
      case AlbumLink(:final id):
        await openAlbum(context, id);
      case ArtistLink(:final id):
        await openArtist(context, ArtistRef(id, '歌手'));
      case UserLink(:final id):
        await openUser(context, id);
      case ListenTogetherLink(:final rawUrl):
        if (!AccountScope.read(context).isLoggedIn) {
          AppScope.toast('请先登录后再加入一起听');
          await LoginPage.open(context);
          return;
        }
        await services.listen.join(rawUrl);
        if (!context.mounted) return;
        await ListenTogetherPage.open(context);
    }
  } on ApiException catch (e) {
    if (e.code == 301 && context.mounted) {
      await LoginPage.open(context);
      return;
    }
    AppScope.toast('打开链接失败：$e');
  } catch (e) {
    AppScope.toast('打开链接失败：$e');
  }
}

/// 监听 Android 原生层通过 `ACTION_VIEW` 传进来的初始链接和热启动链接。
class AppLinksBridge {
  AppLinksBridge._();

  static const _channel = MethodChannel('netease_client/links');

  static void attach(ValueChanged<String> onLink) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') {
        final link = call.arguments as String?;
        if (link != null && link.isNotEmpty) onLink(link);
      }
    });
    unawaited(_fetchInitial(onLink));
  }

  static Future<void> _fetchInitial(ValueChanged<String> onLink) async {
    try {
      final link = await _channel.invokeMethod<String>('initialLink');
      if (link != null && link.isNotEmpty) onLink(link);
    } on MissingPluginException {
      // 测试环境或非 Android 端没有原生通道。
    } on PlatformException {
      // 忽略通道异常。
    }
  }

  static void detach() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler(null);
  }
}
