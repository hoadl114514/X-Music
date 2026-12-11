// QQ 音乐歌词：联想搜索 → 按顺序试前三个结果（标题、版本、时长对得上，歌手放宽）→ 下载并解密 QRC。
//
// 搜索、下载接口和 QRC 时间语义参考 Lyricify Lyrics Helper（Apache-2.0，Copyright 2023 XY Wang, WXRIW）；
// 版本识别与置信度判定移植自作者此前的 Python 插件。详见 THIRD_PARTY_NOTICES.md。

import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../data/models.dart';
import 'lyric_parser.dart';
import 'qrc_decrypter.dart';

class QqSong {
  const QqSong({
    required this.id,
    required this.name,
    required this.artists,
    required this.album,
    required this.durationMs,
    this.subtitle = '',
  });

  final int id;
  final String name;
  final List<String> artists;
  final String album;
  final int durationMs;
  final String subtitle;
}

class QqMatch {
  const QqMatch(this.song, this.score, this.durationDiffMs);

  final QqSong song;
  final double score;
  final int durationDiffMs;
}

/// 下载到的原始歌词文本。
typedef QqLyricTexts = ({String original, String translation, String romaji});

/// QQ 的 musicu 接口按 IP 限流：短时间内请求太多时返回 `code: 2001`，大约一分钟后恢复。
class QqRateLimitedException implements Exception {
  const QqRateLimitedException();

  @override
  String toString() => 'QQ音乐搜索太频繁，请稍后再试';
}

class QqLyrics {
  QqLyrics({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _headers = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/63.0.3239.132 Safari/537.36',
    'Referer': 'https://c.y.qq.com/',
  };
  static const _timeout = Duration(seconds: 12);
  static final _musicu = Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg');

  /// 按关键词缓存搜索结果：同一首歌重试、换版本时不重复搜。
  static const _searchCacheSize = 64;
  final _searchCache = <String, List<QqSong>>{};

  void close() => _client.close();

  /// 联想搜索每个关键词最多看这么多个结果。
  static const maxResults = 3;

  /// 按联想搜索的顺序依次试前 [maxResults] 个结果：标题、版本、时长对得上（歌手放宽，见 [scoreMatch]）
  /// 就下载歌词，第一个有歌词的就用。这个关键词没有就换下一个关键词。都没有返回 [Lyrics.empty]。
  Future<Lyrics> fetch(Song song) async {
    final primaryArtist = _stripBrackets(song.artist.split(_artistSeparator).first).trim();
    // 去掉 feat.、影视注释等括注再搜一次：这些字常让 QQ 搜不到原曲。
    final plainTitle = searchTitle(song.title);
    // 括注全去掉的标题：括注里是译名、「翻自 xxx」这类时，带着它联想搜索常常什么都搜不到。
    final bareTitle = _stripBrackets(song.title);
    final queries = {
      '${song.title} $primaryArtist'.trim(),
      if (plainTitle.isNotEmpty) '$plainTitle $primaryArtist'.trim(),
      song.title,
      if (bareTitle.isNotEmpty) bareTitle,
    }.toList();
    final tried = <int>{};
    var anyFound = false;
    Object? searchError;
    for (final q in queries) {
      final List<QqSong> found;
      try {
        found = await search(q);
      } catch (e) {
        // 一个关键词搜索失败，继续试下一个。
        searchError = e;
        continue;
      }
      anyFound |= found.isNotEmpty;
      for (final c in found) {
        if (!tried.add(c.id) || scoreMatch(song, c) == null) continue;
        final QqLyricTexts texts;
        try {
          texts = await download(c.id);
        } catch (_) {
          continue;
        }
        if (texts.original.isEmpty) continue;
        final lyrics = LyricParser.build(
          main: texts.original,
          translation: texts.translation,
          romaji: texts.romaji,
          source: LyricSource.qq,
          duration: song.duration,
        );
        if (!lyrics.isEmpty) return lyrics;
      }
    }
    // 一个候选都没搜到又出过错：报错，而不是说 QQ 没有这首歌。
    if (!anyFound && searchError != null) throw searchError;
    return Lyrics.empty;
  }

  /// 搜索候选：联想搜索（smartbox）拿 id，再一次请求批量查歌曲信息补上时长和专辑。
  ///
  /// 不用桌面版搜索 `DoSearchForQQMusicDesktop`：它按 IP 限流，连搜四五次就返回 2001，
  /// 每首歌搜几个关键词，切几首歌就会被封。联想搜索没有这个限制。结果按关键词缓存。
  Future<List<QqSong>> search(String keyword) async {
    if (_searchCache.remove(keyword) case final cached?) {
      return _searchCache[keyword] = cached; // 挪到最新。
    }
    final ids = (await smartboxIds(keyword)).take(maxResults).toList();
    // 批量接口返回的顺序不一定和请求一致，按联想搜索的顺序排回来。
    final info = ids.isEmpty ? const <QqSong>[] : await trackInfo(ids);
    final byId = {for (final s in info) s.id: s};
    final found = [for (final id in ids) ?byId[id]];
    _searchCache[keyword] = found;
    while (_searchCache.length > _searchCacheSize) {
      _searchCache.remove(_searchCache.keys.first);
    }
    return found;
  }

  Future<Map<String, dynamic>> _musicuRequest(Map<String, dynamic> body, String what) async {
    final res = await _client
        .post(
          _musicu,
          headers: {..._headers, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    if (res.statusCode != 200) throw http.ClientException('QQ $what HTTP ${res.statusCode}');
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final req = data is Map ? data['req_1'] : null;
    if (req is Map && req['code'] == 2001) throw const QqRateLimitedException();
    if (data['code'] != 0 || req is! Map || req['code'] != 0) {
      throw http.ClientException('QQ $what接口返回失败');
    }
    return (req['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  /// 联想搜索：最多返回几首歌，只有 id、歌名和歌手，没有时长。
  Future<List<int>> smartboxIds(String keyword) async {
    final res = await _client
        .get(
          Uri.https('c.y.qq.com', '/splcloud/fcgi-bin/smartbox_new.fcg', {
            'key': keyword,
            'format': 'json',
          }),
          headers: _headers,
        )
        .timeout(_timeout);
    if (res.statusCode != 200) throw http.ClientException('QQ 联想搜索 HTTP ${res.statusCode}');
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (data is! Map || data['code'] != 0) throw http.ClientException('QQ 联想搜索接口返回失败');
    final items = ((data['data'] as Map?)?['song'] as Map?)?['itemlist'];
    return [
      for (final e in items is List ? items : const [])
        if (e is Map && (int.tryParse('${e['id']}') ?? 0) > 0) int.parse('${e['id']}'),
    ];
  }

  /// 一次请求批量取歌曲信息（歌名、歌手、专辑、时长）。
  Future<List<QqSong>> trackInfo(List<int> ids) async {
    final data = await _musicuRequest({
      'comm': {'ct': 24, 'cv': 0},
      'req_1': {
        'module': 'music.trackInfo.UniformRuleCtrl',
        'method': 'CgiGetTrackInfo',
        'param': {'ids': ids, 'types': List.filled(ids.length, 0)},
      },
    }, '歌曲信息');
    final tracks = data['tracks'];
    return [for (final e in tracks is List ? tracks : const []) ?_parseSong(e)];
  }

  static QqSong? _parseSong(Object? e) {
    if (e is! Map) return null;
    final id = int.tryParse('${e['id']}') ?? 0;
    var title = '${e['title'] ?? e['name'] ?? ''}';
    final rawName = '${e['name'] ?? ''}';
    if (title.isNotEmpty && rawName.contains(title)) title = rawName;
    final artists = [
      for (final s in (e['singer'] as List?) ?? const [])
        if (s is Map && '${s['name'] ?? ''}'.isNotEmpty) '${s['name']}',
    ];
    if (id <= 0 || title.isEmpty || artists.isEmpty) return null;
    final album = e['album'];
    return QqSong(
      id: id,
      name: title,
      artists: artists,
      album: album is Map ? '${album['title'] ?? album['name'] ?? ''}' : '',
      durationMs: (int.tryParse('${e['interval']}') ?? 0) * 1000,
      subtitle: '${e['subtitle'] ?? ''}',
    );
  }

  Future<QqLyricTexts> download(int songId) async {
    final res = await _client
        .post(
          Uri.parse('https://c.y.qq.com/qqmusic/fcgi-bin/lyric_download.fcg'),
          headers: _headers,
          body: {'version': '15', 'miniversion': '82', 'lrctype': '4', 'musicid': '$songId'},
        )
        .timeout(_timeout);
    if (res.statusCode != 200) throw http.ClientException('QQ 歌词 HTTP ${res.statusCode}');
    return decodeDownloadResponse(utf8.decode(res.bodyBytes, allowMalformed: true));
  }
}

// ------------------------------------------------------------------ 响应解码

final _resultCode = RegExp(r'''<result\b[^>]*\bcode\s*=\s*["']?(-?\d+)''');
final _cdata = RegExp(r'^<!\[CDATA\[([\s\S]*)\]\]>$');

String _field(String xml, String tag) {
  final m = RegExp('<$tag\\b[^>]*>([\\s\\S]*?)</$tag>').firstMatch(xml);
  if (m == null) return '';
  final body = m.group(1)!.trim();
  return (_cdata.firstMatch(body)?.group(1) ?? body).trim();
}

/// 拆出原文、翻译、罗马音三段，各自独立解密：翻译坏了不影响原文。
/// 服务端明确拒绝（`result code` 非 0）时抛 [FormatException]。
QqLyricTexts decodeDownloadResponse(String response) {
  final xml = response.replaceAll('<!--', '').replaceAll('-->', '');
  final code = _resultCode.firstMatch(xml)?.group(1);
  if (code != null && code != '0') throw FormatException('QQ 歌词下载被拒绝：result=$code');
  String decode(String tag) {
    var text = _field(xml, tag);
    if (text.isEmpty) return '';
    try {
      if (RegExp(r'^[0-9a-fA-F\s]+$').hasMatch(text)) text = decryptQrc(text);
      return unwrapLyricContent(text);
    } on FormatException {
      return '';
    }
  }

  return (
    original: decode('content'),
    translation: decode('contentts'),
    romaji: decode('contentroma'),
  );
}

/// 解密后的文本可能是包着 `<Lyric_1 LyricContent="…"/>` 的 XML，也可能直接是 QRC / LRC。
///
/// QQ 的 XML 不规范（属性值里可能有未转义的引号、`<`、`&`），所以不走 XML 解析器，
/// 而是取到 `LyricContent="` 之后、最后一个闭合 `"/>` 之前的内容。
String unwrapLyricContent(String text) {
  text = text.trim();
  if (text.startsWith('﻿')) text = text.substring(1);
  if (!text.startsWith('<')) return text;
  final m = RegExp(r'''<Lyric_1\b[\s\S]*?\bLyricContent\s*=\s*(["'])([\s\S]*)\1\s*/?>''')
      .firstMatch(text);
  if (m == null) return '';
  return _unescapeXml(m.group(2)!);
}

String _unescapeXml(String s) => s.replaceAllMapped(
  RegExp(r'&(amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);'),
  (m) => switch (m.group(1)!) {
    'amp' => '&',
    'lt' => '<',
    'gt' => '>',
    'quot' => '"',
    'apos' => "'",
    final n when n.startsWith('#x') => String.fromCharCode(int.parse(n.substring(2), radix: 16)),
    final n => String.fromCharCode(int.parse(n.substring(1))),
  },
);

// ------------------------------------------------------------------ 匹配

final _artistSeparator = RegExp(
  r'\s+(?:feat\.?|ft\.?|featuring|and|x)\s+|[、,&;／/＆]',
  caseSensitive: false,
);

const _versions = {
  'live': r'\blive\b|现场|演唱会',
  'instrumental': r'\binstrumental\b|\baccompaniment\b|伴奏|纯音乐',
  'cover': r'\bcover\b|翻唱',
  'remix': r'\bremix\b|\bmix\b|混音',
  'sped': r'\bsped[\s-]*up\b|加速|倍速',
  'slow': r'\bslow(?:ed)?\b|慢速|降速',
  'acoustic': r'\bacoustic\b|不插电',
  'demo': r'\bdemo\b|小样',
  'remaster': r'\bremaster(?:ed)?\b|重制|重录',
  'mandarin': r'国语版|普通话版|mandarin\s+version',
  'cantonese': r'粤语版|广东话版|cantonese\s+version',
  'english': r'英文版|英语版|english\s+version',
  'japanese': r'日语版|日文版|japanese\s+version',
  'korean': r'韩语版|韩文版|korean\s+version',
  'clean': r'\bclean\b|消音版',
  'explicit': r'\bexplicit\b',
};

/// 不影响歌词内容和时间轴的标记，比较版本时忽略。
const _cosmeticVersions = {'remaster', 'clean', 'explicit'};
final _versionRes = {
  for (final e in _versions.entries) e.key: RegExp(e.value, caseSensitive: false),
};
final _brackets = RegExp(r'\([^()]*\)|\[[^\[\]]*\]|【[^【】]*】|（[^（）]*）');
final _description = RegExp(
  r'主题曲|片尾曲|片头曲|插曲|推广曲|原声带|soundtrack|^\W*(?:feat\.?|ft\.?|featuring|with)\s',
  caseSensitive: false,
);

String _stripBrackets(String v) =>
    v.replaceAll(_brackets, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// 搜索用的标题：去掉影视注释、feat. 这类括注，保留版本标记。
String searchTitle(String title) => title
    .replaceAllMapped(_brackets, (m) {
      final inner = m.group(0)!.substring(1, m.group(0)!.length - 1);
      return _description.hasMatch(inner) ? ' ' : m.group(0)!;
    })
    .replaceAll(RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 全角转半角、转小写、只留字母数字（含汉字、假名等）。没有做繁简转换。
String normalizeTitle(String v) {
  final sb = StringBuffer();
  for (var r in _unescapeXml(v).runes) {
    if (r >= 0xFF01 && r <= 0xFF5E) r -= 0xFEE0;
    if (r == 0x3000) r = 0x20;
    final ch = String.fromCharCode(r).toLowerCase();
    if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(ch)) sb.write(ch);
  }
  return sb.toString();
}

/// 标题主干 + 版本标记（live、remix、伴奏……）。版本不同的不是同一录音。
({String base, Set<String> versions}) titleKey(String name, [String subtitle = '']) {
  final brackets = _brackets.allMatches(name).map((m) => m.group(0)!).toList();
  final suffix = RegExp(
    r'(?:\s+-\s+|\s+)(live|instrumental|remix|acoustic|demo|remastered|sped up|slowed)(?:\s+version)?$',
    caseSensitive: false,
  ).firstMatch(name);
  final context = [...brackets, subtitle, suffix?.group(0) ?? ''].join(' ');
  final versions = {
    for (final e in _versionRes.entries)
      if (!_cosmeticVersions.contains(e.key) && e.value.hasMatch(context)) e.key,
  };
  var base = suffix == null ? name : name.substring(0, suffix.start);
  base = base.replaceAllMapped(_brackets, (m) {
    final t = m.group(0)!;
    final inner = t.substring(1, t.length - 1);
    return _description.hasMatch(inner) || _versionRes.values.any((r) => r.hasMatch(t)) ? '' : t;
  });
  // 标题末尾不带括号的 feat.：Song feat. Someone。
  base = base.replaceFirst(
    RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false),
    '',
  );
  base = base.replaceFirst(RegExp(r'(?:现场|伴奏|翻唱|加速|慢速|国语|粤语|英文|日语|韩语)版$'), '');
  return (base: normalizeTitle(base), versions: versions);
}

/// 每位歌手的几种写法：完整名、去掉括注的名字、括注里的名字。
/// QQ 常写成 `IU (아이유)`、`防弹少年团 (BTS)`，网易云多半只写其中一个。
List<Set<String>> artistAliases(List<String> names) {
  final out = <Set<String>>[];
  for (final n in names) {
    for (final part in n.split(_artistSeparator)) {
      final full = normalizeTitle(part);
      if (full.isEmpty) continue;
      final keys = {
        full,
        normalizeTitle(part.replaceAll(_brackets, '')),
        for (final m in _brackets.allMatches(part))
          normalizeTitle(m.group(0)!.substring(1, m.group(0)!.length - 1)),
      }..remove('');
      if (out.any((o) => o.first == full)) continue;
      out.add(keys); // 第一个元素是完整名。
    }
  }
  return out;
}

bool _sameArtist(Set<String> a, Set<String> b) => a.any(b.contains);

/// 同一位歌手的宽松判断：别名对上，或者一方的名字包含另一方（至少 2 个字），
/// 比如「异环10AM」和「异环」、「周杰伦」和「周杰伦 Jay Chou」。
bool _similarArtist(Set<String> a, Set<String> b) {
  if (_sameArtist(a, b)) return true;
  for (final x in a) {
    for (final y in b) {
      final (short, long) = x.length <= y.length ? (x, y) : (y, x);
      if (short.runes.length >= 2 && long.contains(short)) return true;
    }
  }
  return false;
}

/// 2 × 最长公共子序列 / 总长，和 difflib 的 ratio 同量纲。
double similarity(String a, String b) {
  if (a.isEmpty && b.isEmpty) return 1;
  final x = a.runes.toList(), y = b.runes.toList();
  var prev = List.filled(y.length + 1, 0);
  for (var i = 1; i <= x.length; i++) {
    final cur = List.filled(y.length + 1, 0);
    for (var j = 1; j <= y.length; j++) {
      cur[j] = x[i - 1] == y[j - 1] ? prev[j - 1] + 1 : max(prev[j], cur[j - 1]);
    }
    prev = cur;
  }
  return 2 * prev[y.length] / (x.length + y.length);
}

bool _setEq(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);

/// 标题主干的几种写法：完整的，和去掉所有括注的。
/// QQ 常在日文、英文歌名后面括注中文译名，比如「今、歩き出す君へ。 (献给此刻迈步前行的你。)」，
/// 网易云多半没有（或者括注的是别的语言），带着括注比就对不上。版本标记不受影响，另外比较。
Set<String> _titleBases(String name, [String subtitle = '']) =>
    {titleKey(name, subtitle).base, titleKey(_stripBrackets(name)).base}..remove('');

double? _titleScore(String source, QqSong c) {
  final t1 = titleKey(source);
  final t2 = titleKey(c.name, c.subtitle);
  if (!_setEq(t1.versions, t2.versions)) return null;
  double? best;
  for (final a in _titleBases(source)) {
    for (final b in _titleBases(c.name, c.subtitle)) {
      final score = similarity(a, b);
      // 短标题必须完全一致：差一个字就可能是另一首歌。
      if (score < 0.88 || (min(a.length, b.length) <= 4 && a != b)) continue;
      if (best == null || score > best) best = score;
    }
  }
  return best;
}

/// 给候选打分；明显不是同一录音时返回 null。满分 100。
QqMatch? scoreMatch(Song source, QqSong c) {
  // 网易云的别名 / 译名也算标题：有些歌两边用的是不同语言的歌名。
  final titleScore = [
    for (final t in [source.title, ?source.subtitle])
      if (t.isNotEmpty) ?_titleScore(t, c),
  ].fold<double?>(null, (a, b) => a == null || b > a ? b : a);
  if (titleScore == null) return null;
  final a1 = artistAliases(
    source.artists.isNotEmpty ? [for (final a in source.artists) a.name] : [source.artist],
  );
  final a2 = artistAliases(c.artists);
  final srcMs = source.duration.inMilliseconds;
  if (srcMs <= 0 || c.durationMs <= 0) return null;
  final diff = (srcMs - c.durationMs).abs();
  if (diff > 10000) return null;
  // 歌手放宽：两边任意一位歌手对得上（含译名、括注别名、一方名字包含另一方）就算。
  // 两边平台常常漏写合作歌手，或者把主唱和 feat. 写反。
  bool inA2(Set<String> a) => a2.any((b) => _similarArtist(a, b));
  final common = a1.where(inA2).length;
  final double artistScore;
  if (common > 0) {
    final overlap = common / (a1.length + a2.length - common);
    artistScore = 0.7 + 0.3 * overlap;
  } else {
    // 一位都对不上（比如两边一个写中文名一个写英文名）：标题完全一样、时长差 3 秒内才算，
    // 免得匹配到别人的同名歌。
    final candidateBases = _titleBases(c.name, c.subtitle);
    final exactTitle = [
      for (final t in [source.title, ?source.subtitle])
        if (t.isNotEmpty) ..._titleBases(t),
    ].any(candidateBases.contains);
    if (!exactTitle || diff > 3000) return null;
    artistScore = 0;
  }
  final durationScore = diff <= 2000
      ? 1.0
      : diff <= 5000
      ? 0.8
      : 0.8 * (10000 - diff) / 5000;
  final album = normalizeTitle(source.album);
  final albumScore = album.isNotEmpty && album == normalizeTitle(c.album) ? 1.0 : 0.0;
  return QqMatch(c, 45 * titleScore + 35 * artistScore + 15 * durationScore + 5 * albumScore, diff);
}
