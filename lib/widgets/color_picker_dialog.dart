import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/miuix_theme.dart';
import 'app_dialog.dart';

/// 通用自定义颜色选择弹窗（支持 HSV 色板 + 色相条 + Hex 输入），
/// 用于 Miuix 强调色、Material 3 主题色和高潮颜色。
Future<Color?> showCustomColorDialog(
  BuildContext context, {
  required Color initialColor,
  String title = '自定义颜色',
}) => showAppDialog<Color>(
  context: context,
  builder: (context) => _CustomColorDialog(initialColor: initialColor, title: title),
);

/// 彩虹色环 + 吸管图标按钮，点击打开自定义颜色选择器。
class CustomColorSwatch extends StatelessWidget {
  const CustomColorSwatch({
    super.key,
    required this.selectedColor,
    required this.selected,
    required this.enabled,
    required this.onTap,
    required this.ring,
    this.tooltip = '自定义颜色',
  });

  /// 当前已选中的自定义颜色（仅当 [selected] 为 true 时展示在中心）。
  final Color? selectedColor;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final Color ring;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final centerColor = selected && selectedColor != null
        ? selectedColor!
        : (dark ? const Color(0xFF141414) : Colors.white);
    final iconColor = selected && selectedColor != null
        ? (ThemeData.estimateBrightnessForColor(centerColor) == Brightness.dark
              ? Colors.white
              : Colors.black87)
        : (dark ? Colors.white : Colors.black87);

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        child: InkResponse(
          onTap: enabled ? onTap : null,
          radius: 26,
          child: Opacity(
            opacity: enabled ? 1 : 0.38,
            child: Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? ring : Colors.transparent, width: 2),
              ),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: [
                      Color(0xFFFF3B30),
                      Color(0xFFFFCC00),
                      Color(0xFF34C759),
                      Color(0xFF00C7BE),
                      Color(0xFF007AFF),
                      Color(0xFFAF52DE),
                      Color(0xFFFF2D55),
                      Color(0xFFFF3B30),
                    ],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: centerColor, shape: BoxShape.circle),
                    child: Icon(Icons.colorize_rounded, size: 16, color: iconColor),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({required this.initialColor, required this.title});

  final Color initialColor;
  final String title;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late HSVColor _hsv;
  late final TextEditingController _hexController;
  bool _editingHex = false;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor.withAlpha(0xFF));
    _hexController = TextEditingController(text: _formatHex(_hsv.toColor()));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  Color get _color => _hsv.toColor();

  void _updateHsv(HSVColor next) {
    setState(() => _hsv = next);
    if (!_editingHex) {
      final hex = _formatHex(next.toColor());
      if (_hexController.text != hex) {
        _hexController.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
    }
  }

  void _onHexChanged(String raw) {
    final cleaned = raw.trim().replaceAll('#', '');
    if (cleaned.length != 6) return;
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return;
    _editingHex = true;
    setState(() => _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed)));
    _editingHex = false;
  }

  static String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0x00FFFFFF;
    return rgb.toRadixString(16).toUpperCase().padLeft(6, '0');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = context.miuix;
    return AppAlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SvPalette(
              hsv: _hsv,
              onChanged: (s, v) => _updateHsv(_hsv.withSaturation(s).withValue(v)),
            ),
            const SizedBox(height: 14),
            _HueBar(
              hue: _hsv.hue,
              onChanged: (h) => _updateHsv(_hsv.withHue(h)),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _color,
                    borderRadius: BorderRadius.circular(m != null ? 12 : 10),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _hexController,
                    onChanged: _onHexChanged,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F#]')),
                      LengthLimitingTextInputFormatter(7),
                    ],
                    decoration: const InputDecoration(
                      prefixText: '#',
                      labelText: '十六进制颜色',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_color),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 2D 饱和度 / 明度色板。
class _SvPalette extends StatelessWidget {
  const _SvPalette({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final void Function(double s, double v) onChanged;

  void _handle(Offset local, Size size) {
    final s = (local.dx / size.width).clamp(0.0, 1.0);
    final v = (1.0 - local.dy / size.height).clamp(0.0, 1.0);
    onChanged(s, v);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, 168);
        return GestureDetector(
          onPanDown: (d) => _handle(d.localPosition, size),
          onPanUpdate: (d) => _handle(d.localPosition, size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: CustomPaint(
                painter: _SvPainter(hsv: hsv),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SvPainter extends CustomPainter {
  const _SvPainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pureHue = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, pureHue],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );

    final pos = Offset(hsv.saturation * size.width, (1 - hsv.value) * size.height);
    canvas.drawCircle(
      pos,
      9,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      pos,
      6.5,
      Paint()
        ..color = hsv.toColor()
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_SvPainter old) => old.hsv != hsv;
}

/// 彩虹色相滑条（0..360°）。
class _HueBar extends StatelessWidget {
  const _HueBar({required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  void _handle(Offset local, double width) {
    onChanged(((local.dx / width).clamp(0.0, 1.0)) * 360.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          onPanDown: (d) => _handle(d.localPosition, width),
          onPanUpdate: (d) => _handle(d.localPosition, width),
          child: SizedBox(
            height: 26,
            width: width,
            child: CustomPaint(painter: _HuePainter(hue: hue)),
          ),
        );
      },
    );
  }
}

class _HuePainter extends CustomPainter {
  const _HuePainter({required this.hue});

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final track = Rect.fromLTWH(0, (size.height - 14) / 2, size.width, 14);
    final rrect = RRect.fromRectAndRadius(track, const Radius.circular(7));
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(track),
    );

    final x = ((hue / 360.0).clamp(0.0, 1.0) * size.width).clamp(10.0, size.width - 10.0);
    final center = Offset(x, size.height / 2);
    canvas.drawCircle(
      center,
      10,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      7.5,
      Paint()
        ..color = HSVColor.fromAHSV(1, hue, 1, 1).toColor()
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_HuePainter old) => old.hue != hue;
}
