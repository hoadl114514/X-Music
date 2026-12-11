import 'models.dart';

/// 导出歌曲列表用的纯文本格式：每行「歌曲名 歌手1/歌手2」。
///
/// 这是各家「导入外部歌单」（QQ 音乐、汽水、Apple Music 的转换工具等）最常识别的写法。
/// 歌名里的换行会换成空格，避免一首歌拆成两行。
String songExportLine(Song song) {
  final names = song.artists.isNotEmpty
      ? [for (final a in song.artists) a.name]
      : song.artist.split(RegExp(r'\s*/\s*'));
  final artists = [
    for (final n in names)
      if (_clean(n) case final c when c.isNotEmpty) c,
  ].join('/');
  final title = _clean(song.title);
  return artists.isEmpty ? title : '$title $artists';
}

/// 整个列表，每首一行，末尾带换行。
String songExportText(Iterable<Song> songs) {
  final buf = StringBuffer();
  for (final s in songs) {
    buf.writeln(songExportLine(s));
  }
  return buf.toString();
}

/// 导出文件名：去掉文件系统不允许的字符，过长截断，加 `.txt`。
String exportFileName(String name) {
  var stem = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_')
      .trim()
      .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
  if (stem.isEmpty) stem = 'songs';
  if (stem.length > 60) stem = stem.substring(0, 60);
  return '$stem.txt';
}

String _clean(String s) => s.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
