// Copyright 2026, compose-miuix-ui contributors (symbol outline decoder)
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/miuix_theme.dart';
import 'miuix_symbol_data.dart';

/// Miuix 可变符号字重预设（与 compose-miuix-ui/miuix `SymbolWeights` 一致）。
abstract final class MiuixSymbolWeights {
  static const double min = 150;
  static const double light = 250;
  static const double normal = 305;
  static const double regular = 330;
  static const double medium = 430;
  static const double demibold = 500;
  static const double max = 700;
}

/// 主题自适应图标：Miuix 主题下自动渲染 HyperOS / Miuix 矢量符号，Material 3 主题下使用标准 Material 图标。
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.weight,
    this.semanticLabel,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final double? weight;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final data = icon;
    if (data != null && context.miuix != null) {
      final mapped = _miuixIconMap[data];
      if (mapped != null) {
        return MiuixSymbolIcon(
          mapped.symbol,
          size: size,
          color: color,
          weight: weight ?? mapped.weight,
          semanticLabel: semanticLabel,
        );
      }
    }
    return Icon(data, size: size, color: color, semanticLabel: semanticLabel);
  }
}

/// 直接渲染单个 [MiuixSymbolData] 矢量符号，自动继承外层 [IconTheme] 的尺寸、颜色与不透明度。
class MiuixSymbolIcon extends StatelessWidget {
  const MiuixSymbolIcon(
    this.symbol, {
    super.key,
    this.size,
    this.color,
    this.weight = MiuixSymbolWeights.regular,
    this.semanticLabel,
  });

  final MiuixSymbolData symbol;
  final double? size;
  final Color? color;
  final double weight;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final iconSize = size ?? theme.size ?? 24.0;
    var iconColor = color ?? theme.color ?? Theme.of(context).colorScheme.onSurface;
    final opacity = theme.opacity ?? 1.0;
    if (opacity != 1.0) {
      iconColor = iconColor.withValues(alpha: iconColor.a * opacity);
    }
    final painted = SizedBox.square(
      dimension: iconSize,
      child: CustomPaint(
        painter: _MiuixSymbolPainter(
          symbol: symbol,
          color: iconColor,
          weight: weight,
        ),
      ),
    );
    if (semanticLabel == null) return painted;
    return Semantics(label: semanticLabel, child: ExcludeSemantics(child: painted));
  }
}

class _MiuixSymbolPainter extends CustomPainter {
  _MiuixSymbolPainter({
    required this.symbol,
    required this.color,
    required this.weight,
  });

  final MiuixSymbolData symbol;
  final Color color;
  final double weight;

  @override
  void paint(Canvas canvas, Size size) {
    final built = _buildPath(symbol, weight);
    if (built.width <= 0 || built.height <= 0) return;
    final scale = math.min(size.width / built.width, size.height / built.height);
    final dx = (size.width - built.width * scale) * 0.5;
    final dy = (size.height - built.height * scale) * 0.5;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale, scale)
      ..drawPath(built.path, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_MiuixSymbolPainter old) =>
      old.symbol != symbol || old.color != color || old.weight != weight;
}

// ---------------------------------------------------------------------------
// TrueType 轮廓 + gvar 字重增量解码器（与 compose-miuix-ui/miuix 一致）
// ---------------------------------------------------------------------------

const _alphabet =
    "!#%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`abcdefghijklmnopqrstuvwxyz{|}~";

final Uint8List _digits = () {
  final table = Uint8List(128);
  for (var i = 0; i < _alphabet.length; i++) {
    table[_alphabet.codeUnitAt(i)] = i;
  }
  return table;
}();

class _DecodedOutline {
  const _DecodedOutline(this.contourEnds, this.curveBits, this.coordinates);
  final Int32List contourEnds;
  final Uint8List curveBits;
  final Int16List coordinates;
}

class _BuiltPath {
  const _BuiltPath(this.path, this.width, this.height);
  final Path path;
  final double width;
  final double height;
}

final _outlineCache = <String, _DecodedOutline>{};
final _pathCache = <(String, int), _BuiltPath>{};

Uint8List _decodeBase91(String encoded) {
  final bytes = Uint8List((encoded.length * 7 + 7) ~/ 8);
  var offset = 0;
  var buffer = 0;
  var pendingBits = 0;
  var i = 0;
  for (; i + 1 < encoded.length; i += 2) {
    final pair = _digits[encoded.codeUnitAt(i)] + 91 * _digits[encoded.codeUnitAt(i + 1)];
    buffer |= pair << pendingBits;
    pendingBits += (pair & 8191) > 88 ? 13 : 14;
    while (pendingBits >= 8) {
      bytes[offset++] = buffer & 0xFF;
      buffer = buffer >>> 8;
      pendingBits -= 8;
    }
  }
  if (i < encoded.length && offset < bytes.length) {
    bytes[offset] = (buffer | (_digits[encoded.codeUnitAt(i)] << pendingBits)) & 0xFF;
  }
  return bytes;
}

_DecodedOutline _decodeOutline(String encoded) {
  return _outlineCache.putIfAbsent(encoded, () {
    final bytes = _decodeBase91(encoded);
    var offset = 0;

    int readUnsigned() {
      var value = 0;
      var shift = 0;
      while (true) {
        final byte = bytes[offset++];
        value |= (byte & 127) << shift;
        if (byte < 128) return value;
        shift += 7;
      }
    }

    int readSigned() {
      final value = readUnsigned();
      return (value >>> 1) ^ -(value & 1);
    }

    final contourCount = readUnsigned();
    final pointCount = readUnsigned();
    final contourEnds = Int32List(contourCount);
    var lastPoint = -1;
    for (var i = 0; i < contourCount; i++) {
      lastPoint += readUnsigned();
      contourEnds[i] = lastPoint;
    }
    final bitEnd = offset + (pointCount + 7) ~/ 8;
    final curveBits = Uint8List.sublistView(bytes, offset, bitEnd);
    offset = bitEnd;

    final coordinates = Int16List(pointCount * 6);
    var x = 0;
    var y = 0;
    for (var i = 0; i < coordinates.length; i += 6) {
      x += readSigned();
      y += readSigned();
      coordinates[i] = x;
      coordinates[i + 1] = y;
    }
    for (final deltaOffset in const [2, 4]) {
      for (var i = deltaOffset; i < coordinates.length; i += 6) {
        coordinates[i] = readSigned();
        coordinates[i + 1] = readSigned();
      }
    }
    return _DecodedOutline(contourEnds, curveBits, coordinates);
  });
}

_BuiltPath _buildPath(MiuixSymbolData symbol, double weight) {
  final clamped = weight.clamp(MiuixSymbolWeights.min, MiuixSymbolWeights.max);
  final key = (symbol.encodedData, clamped.round());
  return _pathCache.putIfAbsent(key, () {
    final outline = _decodeOutline(symbol.encodedData);
    final contourEnds = outline.contourEnds;
    final curveBits = outline.curveBits;
    final coordinates = outline.coordinates;

    final lighter = clamped < MiuixSymbolWeights.regular;
    final deltaOffset = lighter ? 2 : 4;
    final endpoint = lighter ? MiuixSymbolWeights.min : MiuixSymbolWeights.max;
    final fraction = (clamped - MiuixSymbolWeights.regular) / (endpoint - MiuixSymbolWeights.regular);

    double interp(num base, num delta) => base + delta * fraction;
    bool onCurve(int idx) => (curveBits[idx >>> 3] & (1 << (idx & 7))) != 0;
    double px(int idx) => interp(coordinates[idx * 6], coordinates[idx * 6 + deltaOffset]);
    double py(int idx) =>
        symbol.ascent - interp(coordinates[idx * 6 + 1], coordinates[idx * 6 + deltaOffset + 1]);

    final viewportWidth = interp(
      symbol.advanceWidth,
      lighter ? symbol.advanceWidthDeltaMin : symbol.advanceWidthDeltaMax,
    );
    final path = Path()..fillType = PathFillType.nonZero;

    var start = 0;
    for (final end in contourEnds) {
      if (end <= start) {
        start = end + 1;
        continue;
      }
      final startOn = onCurve(start);
      final endOn = onCurve(end);
      final first = startOn ? start + 1 : start;
      final last = !startOn && endOn ? end - 1 : end;
      final startX = startOn ? px(start) : (endOn ? px(end) : (px(end) + px(start)) * 0.5);
      final startY = startOn ? py(start) : (endOn ? py(end) : (py(end) + py(start)) * 0.5);
      path.moveTo(startX, startY);

      var pending = false;
      var controlX = 0.0;
      var controlY = 0.0;
      for (var i = first; i <= last; i++) {
        final nextX = px(i);
        final nextY = py(i);
        if (onCurve(i)) {
          if (pending) {
            path.quadraticBezierTo(controlX, controlY, nextX, nextY);
            pending = false;
          } else {
            path.lineTo(nextX, nextY);
          }
        } else {
          if (pending) {
            path.quadraticBezierTo(
              controlX,
              controlY,
              (controlX + nextX) * 0.5,
              (controlY + nextY) * 0.5,
            );
          }
          controlX = nextX;
          controlY = nextY;
          pending = true;
        }
      }
      if (pending) {
        path.quadraticBezierTo(controlX, controlY, startX, startY);
      }
      path.close();
      start = end + 1;
    }
    return _BuiltPath(path, viewportWidth, symbol.emHeight.toDouble());
  });
}

// ---------------------------------------------------------------------------
// Material IconData -> 官方 Miuix 矢量符号映射表
// ---------------------------------------------------------------------------

typedef _SymbolSpec = ({MiuixSymbolData symbol, double weight});

const _light = MiuixSymbolWeights.light;
const _normal = MiuixSymbolWeights.normal;
const _reg = MiuixSymbolWeights.regular;
const _med = MiuixSymbolWeights.medium;

const Map<IconData, _SymbolSpec> _miuixIconMap = {
  // 导航与基础操作
  Icons.home_outlined: (symbol: MiuixSymbols.homeScreen, weight: _normal),
  Icons.home_rounded: (symbol: MiuixSymbols.homeScreen, weight: _med),
  Icons.library_music_outlined: (symbol: MiuixSymbols.music1, weight: _normal),
  Icons.library_music_rounded: (symbol: MiuixSymbols.music1, weight: _med),
  Icons.explore_outlined: (symbol: MiuixSymbols.compass, weight: _normal),
  Icons.explore_rounded: (symbol: MiuixSymbols.compass, weight: _med),
  Icons.search_rounded: (symbol: MiuixSymbols.search, weight: _reg),
  Icons.more_vert_rounded: (symbol: MiuixSymbols.more, weight: _reg),
  Icons.more_horiz_rounded: (symbol: MiuixSymbols.more, weight: _reg),
  Icons.arrow_back_ios_new_rounded: (symbol: MiuixSymbols.chevronBackward, weight: _reg),
  Icons.chevron_left_rounded: (symbol: MiuixSymbols.chevronBackward, weight: _light),
  Icons.chevron_right_rounded: (symbol: MiuixSymbols.chevronForward, weight: _light),
  Icons.keyboard_arrow_down_rounded: (symbol: MiuixSymbols.expandMore1, weight: _reg),
  Icons.expand_more_rounded: (symbol: MiuixSymbols.expandMore1, weight: _light),
  Icons.arrow_drop_down_rounded: (symbol: MiuixSymbols.expandMore1, weight: _light),
  Icons.keyboard_arrow_up_rounded: (symbol: MiuixSymbols.expandLess, weight: _reg),
  Icons.expand_less_rounded: (symbol: MiuixSymbols.expandLess, weight: _light),
  Icons.close_rounded: (symbol: MiuixSymbols.close1, weight: _reg),
  Icons.add_rounded: (symbol: MiuixSymbols.add, weight: _reg),
  Icons.add_circle_outline_rounded: (symbol: MiuixSymbols.addCircle, weight: _reg),
  Icons.remove_rounded: (symbol: MiuixSymbols.remove1, weight: _reg),
  Icons.check_rounded: (symbol: MiuixSymbols.ok, weight: _med),
  Icons.check_circle_rounded: (symbol: MiuixSymbols.authenticityCheck, weight: _med),
  Icons.task_alt_rounded: (symbol: MiuixSymbols.authenticityCheck, weight: _reg),
  Icons.north_west_rounded: (symbol: MiuixSymbols.topNavigation, weight: _light),

  // 播放与音乐
  Icons.play_arrow_rounded: (symbol: MiuixSymbols.play, weight: _med),
  Icons.pause_rounded: (symbol: MiuixSymbols.pause, weight: _med),
  Icons.skip_next_rounded: (symbol: MiuixSymbols.jumpNext, weight: _med),
  Icons.skip_previous_rounded: (symbol: MiuixSymbols.jumpPrevious, weight: _med),
  Icons.queue_music_rounded: (symbol: MiuixSymbols.playlist, weight: _reg),
  Icons.playlist_play_rounded: (symbol: MiuixSymbols.playlist, weight: _reg),
  Icons.playlist_add_rounded: (symbol: MiuixSymbols.addBookmark, weight: _reg),
  Icons.playlist_remove_rounded: (symbol: MiuixSymbols.remove1, weight: _reg),
  Icons.bookmark_remove_outlined: (symbol: MiuixSymbols.remove1, weight: _reg),
  Icons.music_note_rounded: (symbol: MiuixSymbols.music1, weight: _reg),
  Icons.album_rounded: (symbol: MiuixSymbols.album1, weight: _reg),
  Icons.album_outlined: (symbol: MiuixSymbols.album2, weight: _reg),
  Icons.favorite_rounded: (symbol: MiuixSymbols.favoritesFill, weight: _med),
  Icons.favorite_border_rounded: (symbol: MiuixSymbols.favorites, weight: _reg),
  Icons.repeat_rounded: (symbol: MiuixSymbols.cycle, weight: _reg),
  Icons.headphones_rounded: (symbol: MiuixSymbols.earphones, weight: _reg),
  Icons.headphones_outlined: (symbol: MiuixSymbols.earphones, weight: _normal),
  Icons.graphic_eq_rounded: (symbol: MiuixSymbols.soundWave, weight: _reg),
  Icons.waves_rounded: (symbol: MiuixSymbols.soundWave, weight: _reg),
  Icons.lyrics_outlined: (symbol: MiuixSymbols.editSubtitle, weight: _reg),
  Icons.subject_rounded: (symbol: MiuixSymbols.document, weight: _reg),
  Icons.radio_rounded: (symbol: MiuixSymbols.audio, weight: _reg),
  Icons.high_quality_rounded: (symbol: MiuixSymbols.hd, weight: _reg),
  Icons.mic_rounded: (symbol: MiuixSymbols.microphone, weight: _reg),
  Icons.mic_none_rounded: (symbol: MiuixSymbols.mic, weight: _reg),
  Icons.mic_external_on_rounded: (symbol: MiuixSymbols.microphone, weight: _reg),

  // 人物、社交与歌单管理
  Icons.person_rounded: (symbol: MiuixSymbols.profile, weight: _reg),
  Icons.person_outline_rounded: (symbol: MiuixSymbols.profile, weight: _normal),
  Icons.group_add_rounded: (symbol: MiuixSymbols.sharedMembers, weight: _reg),
  Icons.people_outline_rounded: (symbol: MiuixSymbols.sharedMembers, weight: _normal),
  Icons.person_add_alt_1_rounded: (symbol: MiuixSymbols.contacts, weight: _reg),
  Icons.share_outlined: (symbol: MiuixSymbols.share, weight: _reg),
  Icons.copy_rounded: (symbol: MiuixSymbols.copy, weight: _reg),
  Icons.content_paste_rounded: (symbol: MiuixSymbols.paste, weight: _reg),
  Icons.delete_outline_rounded: (symbol: MiuixSymbols.delete, weight: _reg),
  Icons.delete_sweep_outlined: (symbol: MiuixSymbols.delete, weight: _reg),
  Icons.edit_outlined: (symbol: MiuixSymbols.edit, weight: _reg),
  Icons.refresh_rounded: (symbol: MiuixSymbols.refresh, weight: _reg),
  Icons.download_rounded: (symbol: MiuixSymbols.download, weight: _reg),
  Icons.file_download_outlined: (symbol: MiuixSymbols.download, weight: _reg),
  Icons.history_rounded: (symbol: MiuixSymbols.recent, weight: _reg),
  Icons.show_chart_rounded: (symbol: MiuixSymbols.activity, weight: _reg),
  Icons.calendar_today_rounded: (symbol: MiuixSymbols.date, weight: _reg),
  Icons.translate_rounded: (symbol: MiuixSymbols.translate, weight: _reg),
  Icons.checklist_rounded: (symbol: MiuixSymbols.multiSelect, weight: _reg),
  Icons.drag_handle_rounded: (symbol: MiuixSymbols.drawerListHandle, weight: _reg),
  Icons.link_rounded: (symbol: MiuixSymbols.link, weight: _reg),
  Icons.lock_outline_rounded: (symbol: MiuixSymbols.lock, weight: _reg),
  Icons.open_in_new_rounded: (symbol: MiuixSymbols.openWithOtherApp, weight: _reg),
  Icons.visibility_off_outlined: (symbol: MiuixSymbols.hide, weight: _reg),
  Icons.thumb_down_outlined: (symbol: MiuixSymbols.dislikeSelected, weight: _reg),
  Icons.auto_stories_outlined: (symbol: MiuixSymbols.book, weight: _reg),
  Icons.auto_awesome_rounded: (symbol: MiuixSymbols.dailySelection, weight: _reg),
  Icons.fiber_new_rounded: (symbol: MiuixSymbols.create, weight: _reg),
  Icons.verified_rounded: (symbol: MiuixSymbols.authenticityCheck, weight: _reg),

  // 设置、音频设备与系统
  Icons.palette_outlined: (symbol: MiuixSymbols.theme, weight: _reg),
  Icons.color_lens_outlined: (symbol: MiuixSymbols.theme, weight: _reg),
  Icons.style_outlined: (symbol: MiuixSymbols.systemPersonalization, weight: _reg),
  Icons.wallpaper_rounded: (symbol: MiuixSymbols.wallpaper, weight: _reg),
  Icons.dark_mode_outlined: (symbol: MiuixSymbols.sleep, weight: _reg),
  Icons.nightlight_round: (symbol: MiuixSymbols.sleep, weight: _reg),
  Icons.bedtime_outlined: (symbol: MiuixSymbols.sleep, weight: _reg),
  Icons.av_timer_rounded: (symbol: MiuixSymbols.timer, weight: _reg),
  Icons.system_update_rounded: (symbol: MiuixSymbols.systemUpdate, weight: _reg),
  Icons.info_outline_rounded: (symbol: MiuixSymbols.info, weight: _reg),
  Icons.error_outline_rounded: (symbol: MiuixSymbols.error1, weight: _reg),
  Icons.warning_amber_rounded: (symbol: MiuixSymbols.error1, weight: _reg),
  Icons.notifications_active_outlined: (symbol: MiuixSymbols.notifications, weight: _reg),
  Icons.notifications_off_outlined: (symbol: MiuixSymbols.notificationMuted, weight: _reg),
  Icons.sd_storage_outlined: (symbol: MiuixSymbols.allSdCardData, weight: _reg),
  Icons.speaker_rounded: (symbol: MiuixSymbols.speaker, weight: _reg),
  Icons.speaker_phone_rounded: (symbol: MiuixSymbols.speaker, weight: _reg),
  Icons.speaker_group_rounded: (symbol: MiuixSymbols.speaker, weight: _reg),
  Icons.bluetooth_audio_rounded: (symbol: MiuixSymbols.bluetoothHeadphones, weight: _reg),
  Icons.usb_rounded: (symbol: MiuixSymbols.usb, weight: _reg),
  Icons.phone_android_rounded: (symbol: MiuixSymbols.phone, weight: _reg),
  Icons.tv_rounded: (symbol: MiuixSymbols.tv, weight: _reg),
  Icons.logout_rounded: (symbol: MiuixSymbols.power, weight: _reg),
  Icons.login_rounded: (symbol: MiuixSymbols.key, weight: _reg),
  Icons.manage_accounts_rounded: (symbol: MiuixSymbols.accountsSync, weight: _reg),
  Icons.signal_cellular_alt_rounded: (symbol: MiuixSymbols.signalStrength, weight: _reg),
  Icons.blur_on_rounded: (symbol: MiuixSymbols.background, weight: _reg),
  Icons.text_fields_rounded: (symbol: MiuixSymbols.editSubtitle, weight: _reg),
  Icons.abc_rounded: (symbol: MiuixSymbols.editSubtitle, weight: _reg),
  Icons.auto_mode_rounded: (symbol: MiuixSymbols.tune, weight: _reg),
  Icons.unfold_more_rounded: (symbol: MiuixSymbols.sort1, weight: _light),
};
