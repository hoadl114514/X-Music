import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// 界面用到的颜色角色，按 Material 3 的配色方案生成。
///
/// 页面里用 `context.colors.xxx` 取色，跟着浅色 / 深色 / 动态取色一起变。
/// 字段名沿用旧版（textPrimary、accent……），每个字段对应一个 M3 颜色角色，见 [AppColors.fromScheme]。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.card,
    required this.cardHover,
    required this.border,
    required this.borderStrong,
    required this.outline,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.negative,
  });

  /// 页面底色（M3 surface）。
  final Color background;

  /// 比底色高一级的面（surfaceContainerLow）。
  final Color surface;

  /// 抽屉、底部面板、搜索框（surfaceContainer）。
  final Color surfaceHigh;

  /// 卡片（surfaceContainerHigh）。
  final Color card;

  /// 卡片悬停 / 按下（surfaceContainerHighest）。
  final Color cardHover;

  /// 分隔线（outlineVariant）。
  final Color border;
  final Color borderStrong;
  final Color outline;

  /// 正文（onSurface）。
  final Color textPrimary;

  /// 次要文字（onSurfaceVariant）。
  final Color textSecondary;

  /// 更弱的文字：序号、时长、占位提示。
  final Color textMuted;

  /// 品牌色（primary）：播放中、选中、进度。
  final Color accent;
  final Color accentSoft;
  final Color onAccent;

  /// 红心、推荐理由、错误（M3 error）。
  final Color negative;

  factory AppColors.fromScheme(ColorScheme s) => AppColors(
    background: s.surface,
    surface: s.surfaceContainerLow,
    surfaceHigh: s.surfaceContainer,
    card: s.surfaceContainerHigh,
    cardHover: s.surfaceContainerHighest,
    border: s.outlineVariant,
    borderStrong: s.outline,
    outline: s.outline,
    textPrimary: s.onSurface,
    textSecondary: s.onSurfaceVariant,
    textMuted: Color.alphaBlend(s.onSurfaceVariant.withValues(alpha: 0.87), s.surface),
    accent: s.primary,
    accentSoft: s.primaryFixedDim,
    onAccent: s.onPrimary,
    negative: s.error,
  );

  /// 取当前主题的颜色。主题里没有这个扩展时（测试里直接建 MaterialApp）按配色方案现算。
  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ?? AppColors.fromScheme(theme.colorScheme);
  }

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      background: l(background, other.background),
      surface: l(surface, other.surface),
      surfaceHigh: l(surfaceHigh, other.surfaceHigh),
      card: l(card, other.card),
      cardHover: l(cardHover, other.cardHover),
      border: l(border, other.border),
      borderStrong: l(borderStrong, other.borderStrong),
      outline: l(outline, other.outline),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      accent: l(accent, other.accent),
      accentSoft: l(accentSoft, other.accentSoft),
      onAccent: l(onAccent, other.onAccent),
      negative: l(negative, other.negative),
    );
  }
}

extension AppColorsContext on BuildContext {
  /// 当前主题的颜色，见 [AppColors]。
  AppColors get colors => AppColors.of(this);

  /// 当前主题的 M3 配色方案。
  ColorScheme get scheme => Theme.of(this).colorScheme;
}

/// 圆角，对应 Material 3 的形状等级。
abstract final class AppRadius {
  /// 小标签（extra small）。
  static const double tag = 4;

  /// 列表封面、小卡片（small）。
  static const double small = 8;

  /// 卡片、封面（medium）。
  static const double card = 8;

  /// 大卡片、面板（large）。
  static const double panel = 12;

  /// 抽屉、底部面板、对话框（extra large）。
  static const double sheet = 22;
  static const double cover = 6;
  static const double pill = 999;
}

abstract final class AppShadows {
  static const medium = [BoxShadow(color: Color(0x4D000000), offset: Offset(0, 8), blurRadius: 8)];
  static const heavy = [BoxShadow(color: Color(0x80000000), offset: Offset(0, 8), blurRadius: 24)];
}

/// 主题模式。
enum AppThemeMode {
  system('跟随系统', ThemeMode.system),
  light('浅色', ThemeMode.light),
  dark('深色', ThemeMode.dark);

  const AppThemeMode(this.label, this.mode);

  final String label;
  final ThemeMode mode;

  static AppThemeMode byName(String? name) =>
      values.firstWhere((m) => m.name == name, orElse: () => system);
}

/// 播放器使用同一套配色的深色版本，切歌后已打开的路由也会更新。
class PlayerTheme extends InheritedWidget {
  const PlayerTheme({super.key, required this.dark, required super.child});

  final ThemeData dark;

  static ThemeData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerTheme>()?.dark ??
      AppTheme.fromSeed(AppTheme.signal, Brightness.dark);

  @override
  bool updateShouldNotify(PlayerTheme oldWidget) => dark != oldWidget.dark;
}

abstract final class AppTheme {
  static const transition = Duration(milliseconds: 520);

  static const signal = Color(0xFFFF493E);
  static const likedPalette = [Color(0xFF1ED760), Color(0xFF105937), Color(0xFF1F1A3A)];
  static const sakura = Color(0xFFF5A3C7);

  /// 设置里可选的种子色（关掉动态取色时用）。
  static const seeds = <(String, Color)>[
    ('信号红', signal),
    ('播放绿', Color(0xFF1ED760)),
    ('樱花粉', sakura),
    ('珊瑚红', Color(0xFFE0574F)),
    ('琥珀橙', Color(0xFFE8A13A)),
    ('薄荷绿', Color(0xFF4CAF7D)),
    ('湖水青', Color(0xFF2FA3B5)),
    ('天空蓝', Color(0xFF4A7FD9)),
    ('薰衣草', Color(0xFF8B6FD6)),
  ];

  /// 中性底色让封面保持原色，强调色用于播放、选择和进度。
  static ThemeData fromSeed(Color seed, Brightness brightness, {Color? artwork}) {
    final dark = brightness == Brightness.dark;
    final palette = ColorScheme.fromSeed(seedColor: artwork ?? seed, brightness: brightness);
    // 用色调化的容器做低比例混合，避免纯白封面把暗色卡片漂白。
    Color tint(Color base, double strength) =>
        artwork == null ? base : Color.lerp(base, palette.primaryContainer, strength)!;
    Color neutral(int light, int night) => Color(dark ? night : light);
    final surface = tint(neutral(0xFFF7F7F5, 0xFF0B0B0B), 0.16);
    final ink = neutral(0xFF111111, 0xFFF8F8F8);
    final accent = artwork == null && seed == signal
        ? neutral(0xFFB91B12, 0xFFFF7167)
        : palette.primary;
    final panel = tint(neutral(0xFFEAEAE8, 0xFF222222), 0.22);
    return build(
      palette.copyWith(
        surface: surface,
        surfaceContainerLowest: neutral(0xFFFFFFFF, 0xFF000000),
        surfaceContainerLow: tint(neutral(0xFFFFFFFF, 0xFF151515), 0.12),
        surfaceContainer: tint(neutral(0xFFF0F0EE, 0xFF1B1B1B), 0.18),
        surfaceContainerHigh: panel,
        surfaceContainerHighest: tint(neutral(0xFFE2E2DF, 0xFF2C2C2C), 0.26),
        onSurface: ink,
        onSurfaceVariant: neutral(0xFF565654, 0xFFBCBCBC),
        outlineVariant: neutral(0xFFD6D6D3, 0xFF353535),
        outline: neutral(0xFF747474, 0xFF929292),
        primary: accent,
        primaryContainer: Color.lerp(panel, accent, dark ? 0.14 : 0.08),
        onPrimaryContainer: ink,
        onPrimary: accent.computeLuminance() > 0.18 ? Colors.black : Colors.white,
        secondaryContainer: panel,
        onSecondaryContainer: ink,
        surfaceTint: Colors.transparent,
      ),
    );
  }

  static ThemeData build(ColorScheme scheme) {
    final colors = AppColors.fromScheme(scheme);
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: VisualDensity.standard,
      splashFactory: InkRipple.splashFactory,
    );
    // M3 字号体系（Typography.material2021），中文标题加一点字重更醒目。
    final text = base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
      ),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
      ),
    );
    const largeShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
    );

    return base.copyWith(
      textTheme: text,
      extensions: [colors],
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerHighest,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge?.copyWith(color: scheme.onSurface),
        subtitleTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 24),
        minVerticalPadding: 8,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        labelColor: scheme.surface,
        unselectedLabelColor: scheme.onSurfaceVariant,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: ShapeDecoration(color: scheme.onSurface, shape: const StadiumBorder()),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        hintStyle: WidgetStatePropertyAll(text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant)),
        constraints: const BoxConstraints(minHeight: 56),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainer,
        modalBackgroundColor: scheme.surfaceContainer,
        dragHandleColor: scheme.outline,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.sheet)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.small)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.surfaceContainerHighest,
        contentTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurface),
        actionTextColor: scheme.primary,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.small)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.surfaceContainerHigh,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? scheme.surface : scheme.onSurfaceVariant,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.primaryContainer,
        labelStyle: text.labelLarge?.copyWith(color: scheme.onSurface),
        checkmarkColor: scheme.onSurface,
        shape: const StadiumBorder(),
        side: BorderSide.none,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        shape: largeShape,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        textStyle: text.bodySmall?.copyWith(color: scheme.onSurface),
        waitDuration: const Duration(milliseconds: 500),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.secondaryContainer,
        thumbColor: scheme.primary,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(AppRadius.pill),
        thumbColor: WidgetStatePropertyAll(scheme.onSurface.withValues(alpha: 0.24)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      // M3 页面转场：安卓用新的渐进式转场（新页从右侧滑入并淡入，旧页同步淡出）。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
