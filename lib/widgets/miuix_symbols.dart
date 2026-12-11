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
          opticalScale: mapped.scale,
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
    this.opticalScale = 0.86,
    this.semanticLabel,
  });

  final MiuixSymbolData symbol;
  final double? size;
  final Color? color;
  final double weight;

  /// 视觉边距缩放系数：让 Miuix 矢量轮廓与标准图标的视觉体量保持一致，避免贴边偏大。
  final double opticalScale;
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
          opticalScale: opticalScale,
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
    required this.opticalScale,
  });

  final MiuixSymbolData symbol;
  final Color color;
  final double weight;
  final double opticalScale;

  @override
  void paint(Canvas canvas, Size size) {
    final built = _buildPath(symbol, weight);
    if (built.width <= 0 || built.height <= 0) return;
    final scale = math.min(size.width / built.width, size.height / built.height) * opticalScale;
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
      old.symbol != symbol ||
      old.color != color ||
      old.weight != weight ||
      old.opticalScale != opticalScale;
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
// Material IconData -> 官方 Miuix 矢量符号映射表（仅保留逐一视觉核验、语义完全一致的图标）
// ---------------------------------------------------------------------------

typedef _SymbolSpec = ({MiuixSymbolData symbol, double weight, double scale});

const _light = MiuixSymbolWeights.light;
const _normal = MiuixSymbolWeights.normal;
const _reg = MiuixSymbolWeights.regular;
const _med = MiuixSymbolWeights.medium;

_SymbolSpec _s(MiuixSymbolData symbol, {double weight = _reg, double scale = 0.86}) =>
    (symbol: symbol, weight: weight, scale: scale);

final Map<IconData, _SymbolSpec> _miuixIconMap = {
  // 导航与基础操作
  Icons.search_rounded: _s(MiuixSymbols.search, scale: 0.84),
  Icons.more_vert_rounded: _s(MiuixSymbols.more, scale: 0.78),
  Icons.more_horiz_rounded: _s(MiuixSymbols.moreCircle, scale: 0.86),
  Icons.arrow_back_ios_new_rounded: _s(MiuixSymbols.chevronBackward, scale: 0.80),
  Icons.chevron_left_rounded: _s(MiuixSymbols.chevronBackward, weight: _light, scale: 0.78),
  Icons.chevron_right_rounded: _s(MiuixSymbols.next, weight: _light, scale: 0.72),
  Icons.keyboard_arrow_down_rounded: _s(MiuixSymbols.pageDown, scale: 0.82),
  Icons.expand_more_rounded: _s(MiuixSymbols.pageDown, weight: _light, scale: 0.78),
  Icons.arrow_drop_down_rounded: _s(MiuixSymbols.pageDown, weight: _light, scale: 0.76),
  Icons.keyboard_arrow_up_rounded: _s(MiuixSymbols.pageUp, scale: 0.82),
  Icons.expand_less_rounded: _s(MiuixSymbols.pageUp, weight: _light, scale: 0.78),
  Icons.unfold_more_rounded: _s(MiuixSymbols.expandMore2, weight: _light, scale: 0.80),
  Icons.close_rounded: _s(MiuixSymbols.close1, scale: 0.78),
  Icons.add_rounded: _s(MiuixSymbols.add, scale: 0.80),
  Icons.add_circle_outline_rounded: _s(MiuixSymbols.addCircle, scale: 0.86),
  Icons.remove_rounded: _s(MiuixSymbols.subtractSetCircleBottom, scale: 0.80),
  Icons.check_rounded: _s(MiuixSymbols.ok, weight: _med, scale: 0.82),

  // 音乐与播放相关（切歌、单曲循环/随机、专辑、播放/暂停保留语义清晰且实心的 Material Rounded）
  Icons.music_note_rounded: _s(MiuixSymbols.music1),
  Icons.queue_music_rounded: _s(MiuixSymbols.playlist),
  Icons.playlist_play_rounded: _s(MiuixSymbols.playlist),
  Icons.playlist_add_rounded: _s(MiuixSymbols.addBookmark),
  Icons.favorite_rounded: _s(MiuixSymbols.favoritesFill, weight: _med, scale: 0.84),
  Icons.favorite_border_rounded: _s(MiuixSymbols.favorites, scale: 0.84),
  Icons.headphones_rounded: _s(MiuixSymbols.earphones),
  Icons.headphones_outlined: _s(MiuixSymbols.earphones, weight: _normal),
  Icons.graphic_eq_rounded: _s(MiuixSymbols.soundWave),
  Icons.waves_rounded: _s(MiuixSymbols.soundWave),
  Icons.mic_rounded: _s(MiuixSymbols.microphone),
  Icons.mic_none_rounded: _s(MiuixSymbols.mic),
  Icons.mic_external_on_rounded: _s(MiuixSymbols.microphone),

  // 人物、社交与歌单管理
  Icons.person_rounded: _s(MiuixSymbols.accountsSync, scale: 0.84),
  Icons.person_outline_rounded: _s(MiuixSymbols.contacts, scale: 0.84),
  Icons.group_add_rounded: _s(MiuixSymbols.sharedMembers),
  Icons.people_outline_rounded: _s(MiuixSymbols.sharedMembers, weight: _normal),
  Icons.person_add_alt_1_rounded: _s(MiuixSymbols.contacts),
  Icons.share_outlined: _s(MiuixSymbols.share, scale: 0.84),
  Icons.copy_rounded: _s(MiuixSymbols.copy, scale: 0.84),
  Icons.content_paste_rounded: _s(MiuixSymbols.paste, scale: 0.84),
  Icons.delete_outline_rounded: _s(MiuixSymbols.delete, scale: 0.84),
  Icons.delete_sweep_outlined: _s(MiuixSymbols.delete, scale: 0.84),
  Icons.edit_outlined: _s(MiuixSymbols.edit, scale: 0.84),
  Icons.refresh_rounded: _s(MiuixSymbols.refresh, scale: 0.84),
  Icons.download_rounded: _s(MiuixSymbols.download, scale: 0.84),
  Icons.file_download_outlined: _s(MiuixSymbols.download, scale: 0.84),
  Icons.history_rounded: _s(MiuixSymbols.recent, scale: 0.84),
  Icons.show_chart_rounded: _s(MiuixSymbols.digitalStatistics, scale: 0.84),
  Icons.calendar_today_rounded: _s(MiuixSymbols.date, scale: 0.82),
  Icons.translate_rounded: _s(MiuixSymbols.translate, scale: 0.84),
  Icons.checklist_rounded: _s(MiuixSymbols.multiSelect, scale: 0.84),
  Icons.drag_handle_rounded: _s(MiuixSymbols.drawerListHandle, scale: 0.80),
  Icons.link_rounded: _s(MiuixSymbols.link, scale: 0.84),
  Icons.lock_outline_rounded: _s(MiuixSymbols.lock, scale: 0.84),
  Icons.open_in_new_rounded: _s(MiuixSymbols.forward, scale: 0.82),
  Icons.visibility_off_outlined: _s(MiuixSymbols.hide, scale: 0.84),
  Icons.thumb_down_outlined: _s(MiuixSymbols.dislikeSelected, scale: 0.84),
  Icons.auto_stories_outlined: _s(MiuixSymbols.book, scale: 0.84),
  Icons.subject_rounded: _s(MiuixSymbols.document, scale: 0.84),

  // 设置、音频设备与系统
  Icons.palette_outlined: _s(MiuixSymbols.background, scale: 0.84),
  Icons.color_lens_outlined: _s(MiuixSymbols.background, scale: 0.84),
  Icons.style_outlined: _s(MiuixSymbols.theme, scale: 0.84),
  Icons.av_timer_rounded: _s(MiuixSymbols.timer, scale: 0.84),
  Icons.system_update_rounded: _s(MiuixSymbols.update, scale: 0.84),
  Icons.info_outline_rounded: _s(MiuixSymbols.info, scale: 0.84),
  Icons.error_outline_rounded: _s(MiuixSymbols.error1, scale: 0.84),
  Icons.warning_amber_rounded: _s(MiuixSymbols.error1, scale: 0.84),
  Icons.notifications_active_outlined: _s(MiuixSymbols.notifications, scale: 0.84),
  Icons.notifications_off_outlined: _s(MiuixSymbols.notificationMuted, scale: 0.84),
  Icons.sd_storage_outlined: _s(MiuixSymbols.allSdCardData, scale: 0.82),
  Icons.speaker_rounded: _s(MiuixSymbols.volumeUp, scale: 0.84),
  Icons.speaker_phone_rounded: _s(MiuixSymbols.stereoSpeaker, scale: 0.84),
  Icons.speaker_group_rounded: _s(MiuixSymbols.stereoSpeaker, scale: 0.84),
  Icons.bluetooth_audio_rounded: _s(MiuixSymbols.bluetoothMediaDevice, scale: 0.84),
  Icons.usb_rounded: _s(MiuixSymbols.usb, scale: 0.84),
  Icons.phone_android_rounded: _s(MiuixSymbols.myDevice, scale: 0.84),
  Icons.tv_rounded: _s(MiuixSymbols.tv, scale: 0.84),
  Icons.logout_rounded: _s(MiuixSymbols.remove1, scale: 0.84),
  Icons.login_rounded: _s(MiuixSymbols.key, scale: 0.84),
  Icons.manage_accounts_rounded: _s(MiuixSymbols.contactsCircle, scale: 0.84),
  Icons.signal_cellular_alt_rounded: _s(MiuixSymbols.signalStrength, scale: 0.82),
  Icons.text_fields_rounded: _s(MiuixSymbols.editSubtitle, scale: 0.84),
  Icons.auto_mode_rounded: _s(MiuixSymbols.tune, scale: 0.84),
};
