import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../app/app.dart';
import '../data/models.dart';

const _channel = MethodChannel('netease_client/share');

/// 歌曲的网页链接。
String songShareUrl(Song song) => 'https://music.163.com/#/song?id=${song.id}';

/// 用链接分享歌曲：Android 上弹系统分享面板，其他平台（或原生端不可用时）复制到剪贴板。
Future<void> shareSong(Song song) => shareText(
  songShareUrl(song),
  subject: '${song.title} - ${song.artist}',
  title: '分享歌曲',
  copied: '已复制歌曲链接',
);

/// 分享一段文字（通常是链接）：Android 上弹系统分享面板，其他平台复制到剪贴板并提示 [copied]。
Future<void> shareText(
  String text, {
  String subject = '',
  String title = '分享',
  String copied = '已复制链接',
}) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await _channel.invokeMethod<void>('shareText', {
        'text': text,
        'subject': subject,
        'title': title,
      });
      return;
    } on MissingPluginException {
      // 落到复制链接。
    } on PlatformException {
      // 同上。
    }
  }
  await Clipboard.setData(ClipboardData(text: text));
  AppScope.toast(copied);
}

/// 用浏览器打开链接：Android 上走系统，其他平台（或原生端不可用时）复制到剪贴板。
Future<void> openUrl(String url) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
      if (ok ?? false) return;
    } on MissingPluginException {
      // 落到复制链接。
    } on PlatformException {
      // 同上。
    }
  }
  await Clipboard.setData(ClipboardData(text: url));
  AppScope.toast('已复制链接：$url');
}

/// 保存一个文本文件，返回给用户看的保存位置。
///
/// Android 存到 `Download/X-Music`（Android 9 及以下没有存储权限时先申请，返回 null，授权后再试）；
/// 桌面端存到系统「下载」目录下的 X-Music 文件夹，没有下载目录时用文档目录。
/// 网页端不支持写文件，抛 [UnsupportedError]。
Future<String?> saveTextFile(String name, String text) async {
  if (kIsWeb) throw UnsupportedError('网页端不支持保存文件');
  if (defaultTargetPlatform == TargetPlatform.android) {
    return _channel.invokeMethod<String>('saveText', {'name': name, 'text': text});
  }
  final base = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  final dir = Directory('${base.path}${Platform.pathSeparator}X-Music');
  await dir.create(recursive: true);
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var file = File('${dir.path}${Platform.pathSeparator}$name');
  for (var n = 1; await file.exists(); n++) {
    file = File('${dir.path}${Platform.pathSeparator}$stem ($n)$ext');
  }
  await file.writeAsString(text);
  return file.path;
}
