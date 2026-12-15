import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import '../widgets/miuix_symbols.dart';

/// 界面风格：Miuix（仿 HyperOS，默认）或 Material 3。
enum UiStyle {
  miuix('Miuix'),
  md3('Material 3');

  const UiStyle(this.label);

  final String label;

  static UiStyle byName(String? name) =>
      values.firstWhere((s) => s.name == name, orElse: () => miuix);
}

/// Miuix 风格额外的颜色，M3 配色方案里没有对应的角色。
///
/// 只有 Miuix 主题里有这个扩展，页面用 `context.miuix != null` 判断当前是不是 Miuix 风格。
/// 颜色取自 compose-miuix-ui/miuix 的 `lightColorScheme` / `darkColorScheme`。
@immutable
class MiuixTokens extends ThemeExtension<MiuixTokens> {
  const MiuixTokens({
    required this.card,
    required this.summary,
    required this.smallTitle,
    required this.divider,
    required this.switchOff,
    required this.navBar,
    required this.navItem,
    required this.popupShadow,
    this.blurNav = true,
  });

  /// 卡片底色（Miuix surfaceContainer）：浅色白、深色 #242424。
  final Color card;

  /// 说明文字（onSurfaceVariantSummary）。
  final Color summary;

  /// 分组小标题（onBackgroundVariant）。
  final Color smallTitle;

  /// 分隔线（dividerLine）。
  final Color divider;

  /// 开关关闭时的轨道（secondary）。
  final Color switchOff;

  /// 底部导航的底色（surface）。
  final Color navBar;

  /// 底部导航的图标和文字（onSurfaceContainer），未选中时叠 40% 不透明度。
  final Color navItem;

  /// 弹出菜单的投影。
  final Color popupShadow;

  /// 底栏是否半透明模糊（主题设置里的「底栏毛玻璃」）。
  final bool blurNav;

  static const light = MiuixTokens(
    card: Colors.white,
    summary: Color(0x99000000),
    smallTitle: Color(0xFF8C93B0),
    divider: Color(0xFFE0E0E0),
    switchOff: Color(0xFFE6E6E6),
    navBar: Color(0xFFF7F7F7),
    navItem: Colors.black,
    popupShadow: Color(0x1F000000),
  );

  static const dark = MiuixTokens(
    card: Color(0xFF242424),
    summary: Color(0x80FFFFFF),
    smallTitle: Color(0xFF787E96),
    divider: Color(0xFF393939),
    switchOff: Color(0xFF505050),
    navBar: Colors.black,
    navItem: Color(0xE6FFFFFF),
    popupShadow: Color(0x66000000),
  );

  @override
  MiuixTokens copyWith({bool? blurNav}) => MiuixTokens(
    card: card,
    summary: summary,
    smallTitle: smallTitle,
    divider: divider,
    switchOff: switchOff,
    navBar: navBar,
    navItem: navItem,
    popupShadow: popupShadow,
    blurNav: blurNav ?? this.blurNav,
  );

  @override
  MiuixTokens lerp(MiuixTokens? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return MiuixTokens(
      card: l(card, other.card),
      summary: l(summary, other.summary),
      smallTitle: l(smallTitle, other.smallTitle),
      divider: l(divider, other.divider),
      switchOff: l(switchOff, other.switchOff),
      navBar: l(navBar, other.navBar),
      navItem: l(navItem, other.navItem),
      popupShadow: l(popupShadow, other.popupShadow),
      blurNav: t < 0.5 ? blurNav : other.blurNav,
    );
  }
}

extension MiuixContext on BuildContext {
  /// Miuix 风格的颜色；当前不是 Miuix 风格（Material 3 或播放页的沉浸式主题）时为 null。
  MiuixTokens? get miuix => Theme.of(this).extension<MiuixTokens>();
}

/// Miuix 的圆角：卡片 16、底部面板 28、对话框 32，都用平滑过渡的超椭圆圆角。
abstract final class MiuixRadius {
  static const double card = 16;
  static const double sheet = 28;
  static const double dialog = 32;
  static const double popup = 18;
}

/// Miuix 主题里可以自己调的部分，见设置里的「主题设置」。
@immutable
class MiuixOptions {
  const MiuixOptions({
    this.accent = MiuixTheme.sakura,
    this.blurNav = true,
    this.slideTransition = true,
  });

  /// 强调色（主色）。
  final Color accent;

  /// 底栏半透明模糊。
  final bool blurNav;

  /// 侧滑翻页。
  final bool slideTransition;
}

/// 歌曲高潮 / 副歌高亮配色：支持「自动对比色」或用户在主题设置中手动指定预设色。
abstract final class ChorusPalette {
  static const gold = Color(0xFFF08C1A);
  static const crimson = Color(0xFFE94634);
  static const violet = Color(0xFF7B61FF);
  static const cyan = Color(0xFF1AA3B8);
  static const emerald = Color(0xFF2DB46D);
  static const crystalBlue = Color(0xFF3482FF);
  static const rose = Color(0xFFF06A9B);

  static const presets = <(String, Color)>[
    ('鎏金橙', gold),
    ('绯红', crimson),
    ('电光紫', violet),
    ('流光青', cyan),
    ('翡绿', emerald),
    ('冰晶蓝', crystalBlue),
    ('樱霜粉', rose),
  ];

  /// 解析当前主题下实际渲染的高潮颜色：
  /// [custom] 为 null（自动）时默认用鎏金橙；若当前主色 [primary] 本身偏红 / 橙，自动切换为电光紫。
  static Color resolve({
    required Color? custom,
    required Color primary,
    required Brightness brightness,
  }) {
    final dark = brightness == Brightness.dark;
    if (custom != null) {
      return dark ? Color.lerp(custom, Colors.white, 0.14)! : custom;
    }
    final hsv = HSVColor.fromColor(primary);
    final warmPrimary = hsv.saturation > 0.25 && (hsv.hue <= 58 || hsv.hue >= 345);
    if (warmPrimary) {
      return dark ? const Color(0xFFA590FF) : violet;
    }
    return dark ? const Color(0xFFFFB02E) : gold;
  }
}

/// 仿 compose-miuix-ui/miuix 的主题：樱花粉主色、浅灰页面底色、白色圆角卡片、大标题、
/// iOS 式的开关和侧滑转场。
///
/// 页面仍然用 Material 组件，这里把它们的颜色和形状调成 Miuix 的样子；
/// 底栏、顶栏、设置页分组这几处另外按 [MiuixContext.miuix] 换成 Miuix 的布局。
abstract final class MiuixTheme {
  /// 樱花粉，默认强调色。
  static const sakura = Color(0xFFF06A9B);

  /// Miuix 蓝。
  static const blue = Color(0xFF3482FF);

  /// 主题设置里可选的强调色。
  static const accents = <(String, Color)>[
    ('樱花粉', sakura),
    ('Miuix 蓝', blue),
    ('珊瑚红', Color(0xFFE94634)),
    ('琥珀橙', Color(0xFFF08C1A)),
    ('薄荷绿', Color(0xFF2DB46D)),
    ('湖水青', Color(0xFF1AA3B8)),
    ('薰衣草', Color(0xFF7B61FF)),
  ];

  static ThemeData light([MiuixOptions options = const MiuixOptions()]) =>
      _build(Brightness.light, options);
  static ThemeData dark([MiuixOptions options = const MiuixOptions()]) =>
      _build(Brightness.dark, options);

  /// 换成 [accent] 的配色：主色用它，浅色容器是它和卡片底色的混合。
  /// 樱花粉与 Miuix 蓝分别提供针对浅色 / 深色模式手调的配色方案。
  static ColorScheme scheme(Brightness b, [Color accent = sakura]) {
    if (accent == sakura) return _sakuraScheme(b);
    final base = _blueScheme(b);
    if (accent == blue) return base;
    final light = b == Brightness.light;
    final onAccent = accent.computeLuminance() > 0.65 ? Colors.black : Colors.white;
    Color mix(Color bg, double a) => Color.alphaBlend(accent.withValues(alpha: a), bg);
    final container = light ? mix(Colors.white, 0.1) : mix(const Color(0xFF242424), 0.28);
    return base.copyWith(
      primary: accent,
      onPrimary: onAccent,
      secondary: accent,
      onSecondary: onAccent,
      tertiary: accent,
      onTertiary: onAccent,
      primaryContainer: container,
      tertiaryContainer: container,
      onPrimaryContainer: light
          ? Color.lerp(accent, Colors.black, 0.2)
          : Color.lerp(accent, Colors.white, 0.35),
      onTertiaryContainer: accent,
      primaryFixed: mix(Colors.white, 0.3),
      primaryFixedDim: mix(Colors.white, 0.5),
      inversePrimary: mix(Colors.white, 0.5),
    );
  }

  static ColorScheme _sakuraScheme(Brightness b) => b == Brightness.light
      ? _blueScheme(b).copyWith(
          primary: sakura,
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFFDECF2),
          onPrimaryContainer: const Color(0xFFB83B6C),
          primaryFixed: const Color(0xFFFAD6E3),
          primaryFixedDim: const Color(0xFFF6B6CD),
          secondary: sakura,
          onSecondary: Colors.white,
          tertiary: const Color(0xFFF48FB1),
          onTertiary: Colors.white,
          tertiaryContainer: const Color(0xFFFDECF2),
          onTertiaryContainer: const Color(0xFFD64E82),
          inversePrimary: const Color(0xFFF8BBD0),
        )
      : _blueScheme(b).copyWith(
          primary: const Color(0xFFF27BA6),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFF462634),
          onPrimaryContainer: const Color(0xFFFFB5CF),
          primaryFixed: const Color(0xFFF8BBD0),
          primaryFixedDim: const Color(0xFFF48FB1),
          secondary: const Color(0xFFF27BA6),
          onSecondary: Colors.white,
          tertiary: const Color(0xFFF48FB1),
          onTertiary: Colors.white,
          tertiaryContainer: const Color(0xFF462634),
          onTertiaryContainer: const Color(0xFFFF9EBF),
          inversePrimary: const Color(0xFFC94B7C),
        );

  static ColorScheme _blueScheme(Brightness b) => b == Brightness.light
      ? const ColorScheme(
          brightness: Brightness.light,
          primary: Color(0xFF3482FF),
          onPrimary: Colors.white,
          primaryContainer: Color(0xFFEAF2FF),
          onPrimaryContainer: Color(0xFF1C64D9),
          primaryFixed: Color(0xFFD6E6FF),
          primaryFixedDim: Color(0xFFAECDFF),
          secondary: Color(0xFF3482FF),
          onSecondary: Colors.white,
          // 入口卡片等用 secondaryContainer 的块：Miuix 里是白色卡片。
          secondaryContainer: Colors.white,
          onSecondaryContainer: Colors.black,
          tertiary: Color(0xFF5D9BFF),
          onTertiary: Colors.white,
          tertiaryContainer: Color(0xFFEAF2FF),
          onTertiaryContainer: Color(0xFF3482FF),
          error: Color(0xFFE94634),
          onError: Colors.white,
          errorContainer: Color(0xFFFDF6F4),
          onErrorContainer: Color(0xFF410002),
          surface: Color(0xFFF7F7F7),
          onSurface: Colors.black,
          onSurfaceVariant: Color(0xFF666666),
          surfaceDim: Color(0xFFEDEDED),
          surfaceBright: Colors.white,
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: Colors.white,
          surfaceContainerHigh: Color(0xFFF0F0F0),
          surfaceContainerHighest: Colors.white,
          outline: Color(0xFFD9D9D9),
          outlineVariant: Color(0xFFE0E0E0),
          shadow: Colors.black,
          scrim: Colors.black,
          inverseSurface: Color(0xFF303030),
          onInverseSurface: Color(0xFFF2F2F2),
          inversePrimary: Color(0xFF99C7F1),
          surfaceTint: Colors.transparent,
        )
      : const ColorScheme(
          brightness: Brightness.dark,
          primary: Color(0xFF277AF7),
          onPrimary: Colors.white,
          primaryContainer: Color(0xFF2B3B54),
          onPrimaryContainer: Color(0xFF8AB4FF),
          primaryFixed: Color(0xFF99C7F1),
          primaryFixedDim: Color(0xFF6EA8F0),
          secondary: Color(0xFF277AF7),
          onSecondary: Colors.white,
          secondaryContainer: Color(0xFF242424),
          onSecondaryContainer: Color(0xE6FFFFFF),
          tertiary: Color(0xFF338FE4),
          onTertiary: Colors.white,
          tertiaryContainer: Color(0xFF2B3B54),
          onTertiaryContainer: Color(0xFF4788FF),
          error: Color(0xFFF12522),
          onError: Colors.white,
          errorContainer: Color(0xFF2E0603),
          onErrorContainer: Color(0xFFFFDAD6),
          surface: Colors.black,
          onSurface: Color(0xFFF2F2F2),
          onSurfaceVariant: Color(0xFF8F8F8F),
          surfaceDim: Colors.black,
          surfaceBright: Color(0xFF2D2D2D),
          surfaceContainerLowest: Colors.black,
          surfaceContainerLow: Color(0xFF242424),
          surfaceContainer: Color(0xFF242424),
          surfaceContainerHigh: Color(0xFF2D2D2D),
          surfaceContainerHighest: Color(0xFF242424),
          outline: Color(0xFF404040),
          outlineVariant: Color(0xFF393939),
          shadow: Colors.black,
          scrim: Colors.black,
          inverseSurface: Color(0xFFE9E9E9),
          onInverseSurface: Color(0xFF242424),
          inversePrimary: Color(0xFF0073DD),
          surfaceTint: Colors.transparent,
        );

  static ThemeData _build(Brightness brightness, MiuixOptions options) {
    final s = scheme(brightness, options.accent);
    final m = (brightness == Brightness.light ? MiuixTokens.light : MiuixTokens.dark).copyWith(
      blurNav: options.blurNav,
    );
    final colors = AppColors(
      background: s.surface,
      surface: m.card,
      surfaceHigh: m.card,
      card: m.card,
      cardHover: s.surfaceContainerHigh,
      border: m.divider,
      borderStrong: s.outline,
      outline: s.outline,
      textPrimary: s.onSurface,
      textSecondary: s.onSurfaceVariant,
      textMuted: brightness == Brightness.light ? const Color(0xFF959595) : const Color(0xFF737373),
      accent: s.primary,
      accentSoft: s.primaryFixedDim,
      onAccent: s.onPrimary,
      negative: s.error,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: s,
      visualDensity: VisualDensity.standard,
      // Miuix 按下时整块变暗，没有水波纹。
      splashFactory: NoSplash.splashFactory,
    );
    // Miuix 字号：标题 17 / 正文 16 / 说明 14 / 脚注 13 / 11。
    final t = base.textTheme;
    final text = t.copyWith(
      headlineMedium: t.headlineMedium?.copyWith(fontSize: 32, fontWeight: FontWeight.w500),
      headlineSmall: t.headlineSmall?.copyWith(fontSize: 24, fontWeight: FontWeight.w600),
      titleLarge: t.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w600),
      titleMedium: t.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w500),
      titleSmall: t.titleSmall?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      bodyLarge: t.bodyLarge?.copyWith(fontSize: 16),
      bodyMedium: t.bodyMedium?.copyWith(fontSize: 14),
      bodySmall: t.bodySmall?.copyWith(fontSize: 13),
      labelLarge: t.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      labelSmall: t.labelSmall?.copyWith(fontSize: 11),
    );
    RoundedSuperellipseBorder squircle(double r) =>
        RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(r)));
    final cardShape = squircle(MiuixRadius.card);
    final buttonShape = squircle(MiuixRadius.card);
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);

    return base.copyWith(
      textTheme: text,
      extensions: [colors, m],
      scaffoldBackgroundColor: s.surface,
      canvasColor: s.surface,
      highlightColor: s.onSurface.withValues(alpha: 0.06),
      hoverColor: s.onSurface.withValues(alpha: 0.04),
      appBarTheme: AppBarTheme(
        backgroundColor: s.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: text.titleLarge?.copyWith(color: s.onSurface, fontWeight: FontWeight.w500),
        iconTheme: IconThemeData(color: s.onSurface),
        actionsIconTheme: IconThemeData(color: s.onSurface),
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const AppIcon(Icons.arrow_back_ios_new_rounded, size: 22),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: m.card,
        shape: cardShape,
        clipBehavior: Clip.antiAlias,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: s.onSurfaceVariant,
        titleTextStyle: text.bodyLarge?.copyWith(color: s.onSurface, fontWeight: FontWeight.w500),
        subtitleTextStyle: text.bodyMedium?.copyWith(color: m.summary),
        leadingAndTrailingTextStyle: text.bodyMedium?.copyWith(color: m.summary),
        contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 16),
        minVerticalPadding: 12,
        selectedColor: s.primary,
      ),
      dividerTheme: DividerThemeData(color: m.divider, thickness: 0.5, space: 1),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: m.navBar,
        indicatorColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 64,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: s.surface,
        surfaceTintColor: Colors.transparent,
        scrimColor: Colors.black.withValues(alpha: brightness == Brightness.light ? 0.3 : 0.6),
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: s.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: s.primaryContainer,
        indicatorShape: cardShape,
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(s.surfaceContainerHigh),
        hintStyle: WidgetStatePropertyAll(text.bodyLarge?.copyWith(color: m.summary)),
        shape: WidgetStatePropertyAll(squircle(MiuixRadius.card)),
        constraints: const BoxConstraints(minHeight: 48),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: s.surfaceContainerHigh,
        hintStyle: TextStyle(color: m.summary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MiuixRadius.card),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MiuixRadius.card),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MiuixRadius.card),
          borderSide: BorderSide(color: s.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: m.card,
        modalBackgroundColor: m.card,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: s.outline,
        dragHandleSize: const Size(40, 4),
        modalBarrierColor: const Color(0x33000000),
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(MiuixRadius.sheet)),
        ),
      ),
      // Miuix 的对话框贴着屏幕底部，大圆角。
      dialogTheme: DialogThemeData(
        backgroundColor: m.card,
        surfaceTintColor: Colors.transparent,
        alignment: Alignment.bottomCenter,
        insetPadding: const EdgeInsets.fromLTRB(12, 24, 12, 16),
        // 和 Miuix 一样左右铺满（只留边距），单选列表对话框也一样宽。
        constraints: const BoxConstraints(minWidth: double.infinity),
        shape: squircle(MiuixRadius.dialog),
        titleTextStyle: text.titleLarge?.copyWith(color: s.onSurface, fontWeight: FontWeight.w500),
        contentTextStyle: text.bodyLarge?.copyWith(color: s.onSurfaceVariant),
        // 玻璃对话框后面只压暗一点（miuix GlassDialogDefaults.ScrimColor），模糊在对话框自己身上。
        barrierColor: const Color(0x33000000),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: m.card,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shadowColor: m.popupShadow,
        shape: squircle(MiuixRadius.popup),
        textStyle: text.bodyLarge?.copyWith(color: s.onSurface, fontWeight: FontWeight.w500),
        menuPadding: const EdgeInsets.symmetric(vertical: 8),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(m.card),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(12),
          shadowColor: WidgetStatePropertyAll(m.popupShadow),
          shape: WidgetStatePropertyAll(squircle(MiuixRadius.popup)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: s.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(color: s.onInverseSurface),
        actionTextColor: s.inversePrimary,
        shape: squircle(MiuixRadius.card),
      ),
      chipTheme: ChipThemeData(
        shape: squircle(12),
        side: BorderSide.none,
        backgroundColor: s.surfaceContainerHigh,
        selectedColor: s.primaryContainer,
        labelStyle: text.bodyMedium?.copyWith(color: s.onSurface),
        secondaryLabelStyle: text.bodyMedium?.copyWith(color: s.primary),
        checkmarkColor: s.primary,
        showCheckmark: false,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: WidgetStatePropertyAll(squircle(12)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? s.primary : s.surfaceContainerHigh,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? s.onPrimary : s.onSurface,
          ),
        ),
      ),
      // 主按钮：主色底白字；次按钮（TextButton 以外的灰底按钮）用 secondaryContainer。
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 44),
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: s.surfaceContainerHigh,
          foregroundColor: s.onSurface,
          minimumSize: const Size(64, 44),
          padding: buttonPadding,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: s.surfaceContainerHigh,
          foregroundColor: s.onSurface,
          side: BorderSide.none,
          minimumSize: const Size(64, 44),
          padding: buttonPadding,
          shape: buttonShape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: s.primary,
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: s.onSurface),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: s.primary,
        foregroundColor: s.onPrimary,
        elevation: 4,
        shape: const CircleBorder(),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: ShapeDecoration(color: s.inverseSurface, shape: squircle(10)),
        textStyle: text.bodySmall?.copyWith(color: s.onInverseSurface),
        waitDuration: const Duration(milliseconds: 500),
      ),
      // Miuix 开关：轨道主色 / 浅灰，白色圆点，没有描边，开关两态圆点一样大。
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? (brightness == Brightness.light ? const Color(0xFFFCFCFC) : const Color(0xFF797979))
              : Colors.white,
        ),
        trackColor: WidgetStateProperty.resolveWith((states) {
          final on = states.contains(WidgetState.selected);
          if (states.contains(WidgetState.disabled)) {
            return on
                ? Color.alphaBlend(
                    s.primary.withValues(alpha: brightness == Brightness.light ? 0.32 : 0.35),
                    m.card,
                  )
                : (brightness == Brightness.light
                      ? const Color(0xFFF0F0F0)
                      : const Color(0xFF3F3F3F));
          }
          return on ? s.primary : m.switchOff;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackOutlineWidth: const WidgetStatePropertyAll(0),
        // 给圆点一个空图标，未选中时圆点也是选中时的大小。
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const CircleBorder(),
        side: BorderSide(color: s.outline, width: 1.5),
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? s.primary : Colors.transparent,
        ),
        checkColor: const WidgetStatePropertyAll(Colors.white),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? s.primary : s.outline,
        ),
      ),
      // Miuix 滑块：粗轨道，白色圆点。
      sliderTheme: SliderThemeData(
        trackHeight: 6,
        activeTrackColor: s.primary,
        inactiveTrackColor: brightness == Brightness.light
            ? const Color(0x14000000)
            : const Color(0x26FFFFFF),
        thumbColor: Colors.white,
        overlayColor: Colors.transparent,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10, elevation: 2),
        trackShape: const RoundedRectSliderTrackShape(),
        // ignore: deprecated_member_use
        year2023: true,
      ),
      // Miuix 的 TabRow：没有下划线，选中的标签是一块圆角底色。
      tabBarTheme: TabBarThemeData(
        labelColor: s.onSurface,
        unselectedLabelColor: m.summary,
        indicator: ShapeDecoration(
          color: brightness == Brightness.light ? Colors.white : const Color(0xFF2D2D2D),
          shape: squircle(12),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        dividerHeight: 0,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        labelPadding: const EdgeInsets.symmetric(horizontal: 16),
        labelStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(4),
        radius: const Radius.circular(AppRadius.pill),
        thumbColor: WidgetStatePropertyAll(s.onSurface.withValues(alpha: 0.2)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: s.primary,
        linearTrackColor: s.surfaceContainerHigh,
        circularTrackColor: Colors.transparent,
      ),
      // HyperOS 式转场：新页从右侧推入，旧页向左让开，可以从左边缘侧滑返回。
      // 主题设置里关掉「侧滑翻页」时用 Material 的淡入转场。
      pageTransitionsTheme: options.slideTransition
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: CupertinoPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
                TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
              },
            )
          : const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
              },
            ),
    );
  }
}
