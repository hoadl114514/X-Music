import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../app/orientation.dart';
import '../../data/format.dart';
import '../../data/models.dart';
import '../../state/player_controller.dart';
import '../../theme/app_theme.dart';
import '../../theme/miuix_theme.dart';
import '../../widgets/backdrop_color.dart';
import '../../widgets/copy_sheet.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/flow_background.dart';
import '../../widgets/image_viewer.dart';
import '../../widgets/miuix_widgets.dart';
import '../../widgets/motion.dart';
import '../../widgets/round_icon_button.dart';
import '../../widgets/share.dart';
import '../listen_together_page.dart';
import '../music/nav.dart';
import 'lyrics_view.dart';
import 'player_controls.dart';
import 'song_menu.dart';
import 'song_wiki_view.dart';
import '../../widgets/miuix_symbols.dart';

/// 从底部滑出的页面路由。
Route<void> slideUpRoute(Widget page) => PageRouteBuilder<void>(
  transitionDuration: const Duration(milliseconds: 380),
  reverseTransitionDuration: const Duration(milliseconds: 300),
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (context, animation, _, child) => SlideTransition(
    position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
      CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
    ),
    child: child,
  ),
);

/// 打开播放页；[showLyrics] 为 true 时直接显示歌词。
///
/// Miuix 风格下继承主界面的浅色 / 深色双色主题（卡片化双色播放页）；
/// Material 3 风格下保持原来的沉浸式暗色主题。
Future<void> openNowPlaying(BuildContext context, {bool showLyrics = false}) {
  final miuix = context.miuix != null;
  final page = NowPlayingPage(initialLyrics: showLyrics);
  return Navigator.of(context).push(
    slideUpRoute(miuix ? page : Theme(data: _immersive, child: page)),
  );
}

final _immersive = AppTheme.immersive();

/// 全屏播放页：竖屏为三页左右滑动（百科 ← 封面 → 歌词），横屏自动切换为左右分栏（左封面控制、右歌词/百科）。
///
/// Miuix 风格下为双色卡片化布局：浅灰 / 纯黑底色叠加柔和的封面微光，
/// 顶部用分段胶囊切换三页，底部控制区收进一张 28dp 超椭圆卡片，歌词和百科也用卡片承托。
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key, this.initialLyrics = false});

  final bool initialLyrics;

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  static const _hPad = EdgeInsets.symmetric(horizontal: 24);
  static const _miuixPad = EdgeInsets.symmetric(horizontal: 16);

  // 从左到右：百科、封面、歌词。右滑看百科，左滑看歌词。
  static const _wikiPage = 0;
  static const _coverPage = 1;
  static const _lyricsPage = 2;

  late final _pages = PageController(initialPage: widget.initialLyrics ? _lyricsPage : _coverPage);

  /// 只在封面页显示进度条和播放按钮；百科页和歌词页收起，留更多空间给内容。
  late bool _controlsHidden = _pages.initialPage != _coverPage;

  /// 横屏右侧栏当前是否显示歌曲百科（false 显示歌词）。
  bool _landscapeWiki = false;

  @override
  void initState() {
    super.initState();
    AppOrientation.allowAutoRotate();
    _pages.addListener(() {
      final hidden = (_pages.page ?? _coverPage.toDouble()).round() != _coverPage;
      if (hidden != _controlsHidden) setState(() => _controlsHidden = hidden);
    });
  }

  void _goTo(int page) => _pages.animateToPage(
    page,
    duration: const Duration(milliseconds: 350),
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    AppOrientation.lockPortrait();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final song = player.current;
    if (song == null) return Scaffold(backgroundColor: context.colors.background);

    final m = context.miuix;
    final miuix = m != null;
    final pad = miuix ? _miuixPad : _hPad;
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.width >= 560;

    final controlsBlock = miuix
        ? Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
            child: _MiuixControlCard(song: song),
          )
        : const Padding(
            padding: _hPad,
            child: Column(
              children: [
                SeekBar(),
                SizedBox(height: 4),
                _TrackBadges(),
                SizedBox(height: 12),
                _Controls(),
              ],
            ),
          );

    final body = SafeArea(
      // 左右留白放在每一页里面而不是整个页面外面：PageView 占满屏宽，
      // 滑动时页面从屏幕边缘进出，不会在留白处被切出一道硬边。
      child: landscape
          ? _LandscapeBody(
              song: song,
              showWiki: _landscapeWiki,
              onSelectWiki: (v) => setState(() => _landscapeWiki = v),
            )
          : Column(
              children: [
                Padding(
                  padding: miuix ? const EdgeInsets.symmetric(horizontal: 12) : _hPad,
                  child: _TopBar(
                    controller: _pages,
                    onSelectPage: _goTo,
                    onWiki: () => _goTo(_wikiPage),
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    // 允许封面柔和阴影自然延伸到下方控制区过渡带，避免在 PageView 底边被硬切出一条横线断层。
                    clipBehavior: Clip.none,
                    children: [
                      Padding(
                        padding: pad,
                        child: _WikiPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                      Padding(
                        padding: pad,
                        child: _CoverPane(song: song, onTapCover: () => _goTo(_lyricsPage)),
                      ),
                      Padding(
                        padding: pad,
                        child: _LyricsPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                    ],
                  ),
                ),
                if (!miuix) ...[
                  const SizedBox(height: 8),
                  _PageDots(controller: _pages, count: 3),
                  const SizedBox(height: 8),
                ] else
                  const SizedBox(height: 6),
                ClipRect(
                  clipper: _ControlsClipper(clipBottom: _controlsHidden),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    heightFactor: _controlsHidden ? 0 : 1,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: _controlsHidden ? 0 : 1,
                      child: IgnorePointer(ignoring: _controlsHidden, child: controlsBlock),
                    ),
                  ),
                ),
                // 在一起听房间里时显示一起听条。不在房间时，封面页留一段空白方便拇指按；
                // 百科页和歌词页没有播放控制，不留空白，内容一直铺到底。
                ListenTogetherBar(
                  idleGap: _controlsHidden ? 0 : ListenTogetherBar.defaultIdleGap,
                ),
              ],
            ),
    );

    return Scaffold(
      backgroundColor: miuix ? Theme.of(context).scaffoldBackgroundColor : Colors.black,
      body: GestureDetector(
        // 歌词列表、进度条自己的拖动优先；这里只接空白处的快速下滑。
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 700) Navigator.of(context).maybePop();
        },
        child: miuix
            ? _MiuixPlayerBackdrop(palette: player.palette, child: body)
            : FlowBackground(palette: player.palette, imageUrl: song.coverUrl, child: body),
      ),
    );
  }
}

/// 只在收起动画时按当前高度裁剪底边；封面页展开时四边留足余量，避免把控制卡片的外阴影切成横线断层。
class _ControlsClipper extends CustomClipper<Rect> {
  const _ControlsClipper({required this.clipBottom});

  final bool clipBottom;

  @override
  Rect getClip(Size size) {
    if (size.height <= 0.5) return Rect.zero;
    return Rect.fromLTRB(-48, -48, size.width + 48, clipBottom ? size.height : size.height + 48);
  }

  @override
  bool shouldReclip(_ControlsClipper oldClipper) => oldClipper.clipBottom != clipBottom;
}

/// Miuix 双色播放页背景：浅色下在 #F7F7F7 顶部叠一层柔和的封面主色扩散渐变；
/// 深色下在纯黑顶部透出低饱和封面微光。换歌时平滑过渡。
class _MiuixPlayerBackdrop extends StatelessWidget {
  const _MiuixPlayerBackdrop({required this.palette, required this.child});

  final List<Color> palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final tint = backdropColorFor(palette);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: bg,
        gradient: RadialGradient(
          center: const Alignment(0, -0.78),
          radius: 1.25,
          colors: [
            tint.withValues(alpha: dark ? 0.34 : 0.24),
            tint.withValues(alpha: dark ? 0.14 : 0.09),
            tint.withValues(alpha: 0),
          ],
          stops: const [0, 0.48, 1],
        ),
      ),
      child: child,
    );
  }
}

/// Miuix 封面页底部的统一控制卡片：28dp 超椭圆半透明卡片，收拢歌名、进度条、音质胶囊和主控。
class _MiuixControlCard extends StatelessWidget {
  const _MiuixControlCard({required this.song, this.compact = false});

  final Song song;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix!;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = compact ? 22.0 : 28.0;
    final shape = miuixSquircle(radius);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: m.card.withValues(alpha: dark ? 0.88 : 0.92),
        shape: miuixSquircle(
          radius,
          side: BorderSide(
            color: dark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.9),
            width: 0.8,
          ),
        ),
        shadows: [
          BoxShadow(
            color: dark
                ? Colors.black.withValues(alpha: 0.42)
                : Colors.black.withValues(alpha: 0.07),
            blurRadius: compact ? 18 : 24,
            offset: Offset(0, compact ? 6 : 8),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Padding(
          padding: compact
              ? const EdgeInsets.fromLTRB(16, 12, 16, 12)
              : const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _TitleRow(song: song, large: true, compact: compact),
              SizedBox(height: compact ? 8 : 16),
              const SeekBar(center: _TrackBadges()),
              SizedBox(height: compact ? 8 : 18),
              _Controls(compact: compact),
            ],
          ),
        ),
      ),
    );
  }
}

/// 横屏播放页布局：左栏封面与控制卡片，右栏歌词 / 歌曲百科（顶栏右侧胶囊切换）。
class _LandscapeBody extends StatelessWidget {
  const _LandscapeBody({
    required this.song,
    required this.showWiki,
    required this.onSelectWiki,
  });

  final Song song;
  final bool showWiki;
  final ValueChanged<bool> onSelectWiki;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final miuix = m != null;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final player = PlayerScope.of(context);
    final playing = player.isPlaying;
    final iconColor = miuix ? scheme.onSurface : Colors.white70;
    final subtitleColor = miuix ? m.summary : Colors.white60;
    final radius = miuix ? 18.0 : 12.0;
    final shadowAlpha = miuix
        ? (dark ? (playing ? 0.45 : 0.25) : (playing ? 0.18 : 0.10))
        : (playing ? 0.40 : 0.22);

    const lyrics = ShaderMask(
      shaderCallback: _fadeEdges,
      blendMode: BlendMode.dstIn,
      child: LyricsView(fontSize: 22, anchor: 0.35, depth: true),
    );

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(miuix ? 12 : 20, 4, miuix ? 12 : 20, 2),
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                RoundIconButton(
                  icon: Icons.keyboard_arrow_down_rounded,
                  onPressed: Navigator.of(context).maybePop,
                  tooltip: '收起',
                  color: iconColor,
                  iconSize: 26,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    player.queueTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: subtitleColor),
                  ),
                ),
                _LandscapeRightTabs(showWiki: showWiki, onChanged: onSelectWiki),
                const SizedBox(width: 8),
                RoundIconButton(
                  icon: Icons.share_outlined,
                  onPressed: () {
                    final current = PlayerScope.read(context).current;
                    if (current != null) shareSong(current);
                  },
                  tooltip: '分享',
                  color: iconColor,
                  iconSize: 21,
                ),
                RoundIconButton(
                  icon: Icons.more_horiz_rounded,
                  onPressed: () => showSongMenu(context, onWiki: () => onSelectWiki(true)),
                  tooltip: '更多',
                  color: iconColor,
                  iconSize: 24,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(miuix ? 16 : 24, 4, miuix ? 16 : 24, 12),
            child: Row(
              children: [
                Expanded(
                  flex: 10,
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: GestureDetector(
                              onTap: () => onSelectWiki(!showWiki),
                              onLongPress: song.coverUrl == null
                                  ? null
                                  : () => ImageViewerPage.open(
                                      context,
                                      song.coverUrl!,
                                      title: song.title,
                                    ),
                              child: Hero(
                                tag: 'now-playing-cover',
                                child: AnimatedScale(
                                  scale: playing ? 1 : 0.90,
                                  duration: const Duration(milliseconds: 500),
                                  curve: playing ? Curves.easeOutBack : Curves.easeOutCubic,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 500),
                                    decoration: miuix
                                        ? ShapeDecoration(
                                            shape: miuixSquircle(radius),
                                            shadows: [
                                              BoxShadow(
                                                color: Colors.black.withValues(alpha: shadowAlpha),
                                                offset: Offset(0, playing ? 14 : 8),
                                                blurRadius: playing ? 30 : 16,
                                              ),
                                            ],
                                          )
                                        : BoxDecoration(
                                            borderRadius: BorderRadius.circular(radius),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(alpha: shadowAlpha),
                                                offset: Offset(0, playing ? 14 : 8),
                                                blurRadius: playing ? 28 : 14,
                                              ),
                                            ],
                                          ),
                                    child: CoverArt(
                                      palette: song.palette,
                                      seed: song.id,
                                      imageUrl: song.coverUrl,
                                      radius: radius,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (miuix)
                        _MiuixControlCard(song: song, compact: true)
                      else
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _TitleRow(song: song, large: true, compact: true),
                            const SizedBox(height: 6),
                            const SeekBar(center: _TrackBadges()),
                            const SizedBox(height: 8),
                            const _Controls(compact: true),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 11,
                  child: Column(
                    children: [
                      Expanded(
                        child: showWiki
                            ? ShaderMask(
                                shaderCallback: _fadeEdges,
                                blendMode: BlendMode.dstIn,
                                child: SongWikiView(song: song),
                              )
                            : (miuix
                                  ? const MiuixCard(
                                      radius: 24,
                                      padding: EdgeInsets.symmetric(horizontal: 20),
                                      child: lyrics,
                                    )
                                  : lyrics),
                      ),
                      const ListenTogetherBar(idleGap: 0),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 横屏顶栏右侧的「歌词 | 百科」二段胶囊切换。
class _LandscapeRightTabs extends StatelessWidget {
  const _LandscapeRightTabs({required this.showWiki, required this.onChanged});

  final bool showWiki;
  final ValueChanged<bool> onChanged;

  static const _slotWidth = 50.0;
  static const _inset = 3.0;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = m != null
        ? scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06)
        : Colors.white.withValues(alpha: 0.12);
    final thumbColor = m != null
        ? (dark ? const Color(0xFF2D2D2D) : Colors.white)
        : Colors.white.withValues(alpha: 0.22);
    final activeColor = m != null ? scheme.onSurface : Colors.white;
    final idleColor = m != null ? m.summary : Colors.white70;

    return DecoratedBox(
      decoration: ShapeDecoration(color: trackColor, shape: const StadiumBorder()),
      child: SizedBox(
        width: _slotWidth * 2 + _inset * 2,
        height: 30,
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              left: _inset + (showWiki ? _slotWidth : 0),
              top: _inset,
              bottom: _inset,
              width: _slotWidth,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: thumbColor,
                  shape: const StadiumBorder(),
                  shadows: m != null
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _inset),
              child: Row(
                children: [
                  SizedBox(
                    width: _slotWidth,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(false),
                      child: Center(
                        child: Text(
                          '歌词',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: !showWiki ? FontWeight.w600 : FontWeight.w500,
                            color: !showWiki ? activeColor : idleColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: _slotWidth,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(true),
                      child: Center(
                        child: Text(
                          '百科',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: showWiki ? FontWeight.w600 : FontWeight.w500,
                            color: showWiki ? activeColor : idleColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 封面 / 歌词三页的位置指示（Material 3 沉浸模式下使用）。
class _PageDots extends StatelessWidget {
  const _PageDots({required this.controller, required this.count});

  final PageController controller;
  final int count;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final page = controller.hasClients && controller.position.haveDimensions
            ? controller.page ?? controller.initialPage.toDouble()
            : controller.initialPage.toDouble();
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count; i++)
              Container(
                width: 6 + 8 * (1 - (page - i).abs()).clamp(0.0, 1.0),
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: Color.lerp(
                    Colors.white24,
                    Colors.white70,
                    (1 - (page - i).abs()).clamp(0.0, 1.0),
                  ),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Miuix 顶栏分段胶囊：百科 | 封面 | 歌词，随 PageView 滑动高亮，也可直接点击切换。
class _MiuixSegmentedTabs extends StatelessWidget {
  const _MiuixSegmentedTabs({required this.controller, required this.onSelect});

  final PageController controller;
  final ValueChanged<int> onSelect;

  static const _labels = ['百科', '封面', '歌词'];
  static const _slotWidth = 50.0;
  static const _inset = 3.0;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix!;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06);
    final thumbColor = dark ? const Color(0xFF2D2D2D) : Colors.white;

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final page = controller.hasClients && controller.position.haveDimensions
            ? (controller.page ?? controller.initialPage.toDouble()).clamp(0.0, 2.0)
            : controller.initialPage.toDouble();
        final active = page.round();
        return DecoratedBox(
          decoration: ShapeDecoration(color: trackColor, shape: const StadiumBorder()),
          child: SizedBox(
            width: _slotWidth * _labels.length + _inset * 2,
            height: 32,
            child: Stack(
              children: [
                Positioned(
                  left: _inset + _slotWidth * page,
                  top: _inset,
                  bottom: _inset,
                  width: _slotWidth,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: thumbColor,
                      shape: const StadiumBorder(),
                      shadows: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _inset),
                  child: Row(
                    children: [
                      for (var i = 0; i < _labels.length; i++)
                        SizedBox(
                          width: _slotWidth,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelect(i),
                            child: Center(
                              child: Text(
                                _labels[i],
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: i == active ? FontWeight.w600 : FontWeight.w500,
                                  color: i == active ? scheme.onSurface : m.summary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.controller, required this.onSelectPage, required this.onWiki});

  final PageController controller;
  final ValueChanged<int> onSelectPage;

  /// 「更多」里点「歌曲百科」：翻到百科页。
  final VoidCallback onWiki;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final iconColor = m != null ? scheme.onSurface : Colors.white70;
    final handleColor = m != null ? scheme.onSurface.withValues(alpha: 0.18) : Colors.white38;
    final queueTitle = PlayerScope.of(context).queueTitle;

    if (m != null) {
      return Column(
        children: [
          const SizedBox(height: 6),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(color: handleColor, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 4),
          // 用 Stack 保证三段胶囊始终视觉居中，不受左右按钮数量不对称的影响。
          SizedBox(
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: RoundIconButton(
                    icon: Icons.keyboard_arrow_down_rounded,
                    onPressed: Navigator.of(context).maybePop,
                    tooltip: '收起',
                    color: iconColor,
                    iconSize: 28,
                  ),
                ),
                _MiuixSegmentedTabs(controller: controller, onSelect: onSelectPage),
                Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RoundIconButton(
                        icon: Icons.share_outlined,
                        onPressed: () {
                          final song = PlayerScope.read(context).current;
                          if (song != null) shareSong(song);
                        },
                        tooltip: '分享',
                        color: iconColor,
                        iconSize: 21,
                      ),
                      RoundIconButton(
                        icon: Icons.more_horiz_rounded,
                        onPressed: () => showSongMenu(context, onWiki: onWiki),
                        tooltip: '更多',
                        color: iconColor,
                        iconSize: 24,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (queueTitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                queueTitle,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: m.summary),
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        const SizedBox(height: 6),
        // 下拉提示条。
        Container(
          width: 36,
          height: 5,
          decoration: BoxDecoration(color: handleColor, borderRadius: BorderRadius.circular(3)),
        ),
        Row(
          children: [
            RoundIconButton(
              icon: Icons.keyboard_arrow_down_rounded,
              onPressed: Navigator.of(context).maybePop,
              tooltip: '收起',
              color: Colors.white70,
              iconSize: 28,
            ),
            Expanded(
              child: Text(
                queueTitle,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
            RoundIconButton(
              icon: Icons.share_outlined,
              onPressed: () {
                final song = PlayerScope.read(context).current;
                if (song != null) shareSong(song);
              },
              tooltip: '分享',
              color: Colors.white70,
              iconSize: 22,
            ),
            RoundIconButton(
              icon: Icons.more_horiz_rounded,
              onPressed: () => showSongMenu(context, onWiki: onWiki),
              tooltip: '更多',
              color: Colors.white70,
              iconSize: 24,
            ),
          ],
        ),
      ],
    );
  }
}

/// 封面页：大封面（Miuix 下歌名歌手合并在下方控制卡片里；沉浸模式下放在封面下方）。
class _CoverPane extends StatelessWidget {
  const _CoverPane({required this.song, required this.onTapCover});

  final Song song;
  final VoidCallback onTapCover;

  @override
  Widget build(BuildContext context) {
    final playing = PlayerScope.of(context).isPlaying;
    final miuix = context.miuix != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = miuix ? 22.0 : 14.0;
    final shadowAlpha = miuix
        ? (dark ? (playing ? 0.50 : 0.28) : (playing ? 0.16 : 0.10))
        : (playing ? 0.45 : 0.25);

    return Column(
      children: [
        Expanded(
          child: Center(
            child: Padding(
              padding: miuix ? const EdgeInsets.fromLTRB(16, 6, 16, 14) : EdgeInsets.zero,
              child: GestureDetector(
                onTap: onTapCover,
                onLongPress: song.coverUrl == null
                    ? null
                    : () => ImageViewerPage.open(context, song.coverUrl!, title: song.title),
                child: Hero(
                  tag: 'now-playing-cover',
                  child: AnimatedScale(
                    // 暂停时封面缩小一点，播放时弹回。
                    scale: playing ? 1 : (miuix ? 0.88 : 0.86),
                    duration: const Duration(milliseconds: 500),
                    curve: playing ? Curves.easeOutBack : Curves.easeOutCubic,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 500),
                      decoration: miuix
                          ? ShapeDecoration(
                              shape: miuixSquircle(radius),
                              shadows: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: shadowAlpha),
                                  offset: Offset(0, playing ? (dark ? 20 : 14) : 8),
                                  blurRadius: playing ? (dark ? 44 : 32) : 18,
                                ),
                              ],
                            )
                          : BoxDecoration(
                              borderRadius: BorderRadius.circular(radius),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: shadowAlpha),
                                  offset: Offset(0, playing ? 18 : 8),
                                  blurRadius: playing ? 40 : 20,
                                ),
                              ],
                            ),
                      child: CoverArt(
                        palette: song.palette,
                        seed: song.id,
                        imageUrl: song.coverUrl,
                        radius: radius,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!miuix) ...[
          const SizedBox(height: 16),
          _TitleRow(song: song, large: true),
        ],
      ],
    );
  }
}

/// 歌词页与百科页共用的顶部小封面头栏：Miuix 下用 20dp 超椭圆卡片承托。
class _MiniHeader extends StatelessWidget {
  const _MiniHeader({
    required this.song,
    required this.onTap,
    this.viewable = false,
  });

  final Song song;
  final VoidCallback onTap;
  final bool viewable;

  @override
  Widget build(BuildContext context) {
    final miuix = context.miuix != null;
    Widget cover = CoverArt(
      palette: song.palette,
      seed: song.id,
      imageUrl: song.coverUrl,
      radius: miuix ? 12 : 6,
      shadow: miuix ? null : AppShadows.medium,
    );
    if (viewable) {
      cover = ViewableImage(url: song.coverUrl, title: song.title, child: cover);
    }
    final row = Row(
      children: [
        SizedBox.square(dimension: miuix ? 48 : 52, child: cover),
        const SizedBox(width: 12),
        Expanded(child: _TitleRow(song: song, large: false)),
      ],
    );
    if (miuix) {
      return MiuixCard(
        radius: 20,
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        onTap: onTap,
        child: row,
      );
    }
    return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: row);
  }
}

/// 歌词页（封面右边一页）：顶部小封面和歌名，下面是歌词。点顶部或向右滑回到封面。
class _LyricsPane extends StatelessWidget {
  const _LyricsPane({required this.song, required this.onTapHeader});

  final Song song;
  final VoidCallback onTapHeader;

  @override
  Widget build(BuildContext context) {
    final miuix = context.miuix != null;
    const lyrics = ShaderMask(
      // 上下边缘淡出。
      shaderCallback: _fadeEdges,
      blendMode: BlendMode.dstIn,
      child: LyricsView(fontSize: 26, anchor: 0.28, depth: true),
    );
    return Column(
      children: [
        const SizedBox(height: 4),
        _MiniHeader(song: song, onTap: onTapHeader, viewable: true),
        SizedBox(height: miuix ? 10 : 8),
        Expanded(
          child: miuix
              ? const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: MiuixCard(
                    radius: 24,
                    padding: EdgeInsets.symmetric(horizontal: 18),
                    child: lyrics,
                  ),
                )
              : const ShaderMask(
                  shaderCallback: _fadeEdges,
                  blendMode: BlendMode.dstIn,
                  child: LyricsView(fontSize: 28, anchor: 0.25, depth: true),
                ),
        ),
      ],
    );
  }
}

/// 百科页（封面左边一页）：顶部小封面和歌名，下面是歌曲百科。点顶部或向左滑回到封面。
class _WikiPane extends StatelessWidget {
  const _WikiPane({required this.song, required this.onTapHeader});

  final Song song;
  final VoidCallback onTapHeader;

  @override
  Widget build(BuildContext context) {
    final miuix = context.miuix != null;
    return Column(
      children: [
        const SizedBox(height: 4),
        _MiniHeader(song: song, onTap: onTapHeader),
        SizedBox(height: miuix ? 6 : 0),
        Expanded(
          child: ShaderMask(
            shaderCallback: _fadeEdges,
            blendMode: BlendMode.dstIn,
            child: SongWikiView(song: song),
          ),
        ),
      ],
    );
  }
}

Shader _fadeEdges(Rect r) => const LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
  stops: [0, 0.08, 0.88, 1],
).createShader(r);

class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.song, required this.large, this.compact = false});

  final Song song;
  final bool large;
  final bool compact;

  /// 点歌手名：先选歌手（多位时），再收起播放页、打开歌手主页。
  Future<void> _openArtist(BuildContext context) async {
    final nav = Navigator.of(context);
    final artist = await pickSongArtist(context, song);
    if (artist == null || !nav.mounted) return;
    nav.pop();
    await openArtist(nav.context, artist);
  }

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final miuix = m != null;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = miuix ? scheme.onSurface : Colors.white;
    final artistColor = miuix ? m.summary : Colors.white60;
    final iconColor = miuix ? scheme.onSurface : Colors.white;
    final subtleBg = scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06);

    return Row(
      children: [
        Expanded(
          // 长按歌名 / 歌手选择复制哪个。
          child: GestureDetector(
            onLongPress: () => showCopySongSheet(context, song),
            behavior: HitTestBehavior.opaque,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: large ? (compact ? 18 : 22) : (miuix ? 15.5 : 17),
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                SizedBox(height: compact ? 2 : 3),
                GestureDetector(
                  onTap: song.artists.isEmpty ? null : () => _openArtist(context),
                  child: Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: large ? (compact ? 13 : (miuix ? 15 : 16)) : 13,
                      color: artistColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // 封面页：类 Spotify 的圆圈加号（点开选择收藏到「我喜欢的音乐」或其他歌单）。
        // 百科页和歌词页没有下面的播放控制，换成上一首、播放、下一首。
        if (large) ...[
          RoundIconButton(
            icon: Icons.add_circle_outline_rounded,
            tooltip: '收藏到歌单',
            color: iconColor,
            filled: miuix,
            background: miuix ? subtleBg : null,
            size: compact ? 40 : (miuix ? 46 : 42),
            iconSize: compact ? 24 : (miuix ? 28 : 25),
            onPressed: () => showAddToPlaylistSheet(context, song),
          ),
        ] else ...[
          RoundIconButton(
            icon: Icons.skip_previous_rounded,
            tooltip: '上一首',
            color: iconColor,
            size: 38,
            iconSize: 24,
            onPressed: PlayerScope.read(context).previous,
          ),
          const PlayPauseButton(size: 40),
          RoundIconButton(
            icon: Icons.skip_next_rounded,
            tooltip: '下一首',
            color: iconColor,
            size: 38,
            iconSize: 24,
            onPressed: PlayerScope.read(context).next,
          ),
        ],
      ],
    );
  }
}

/// 进度条下方的标签组：音质胶囊 + 可选的高潮状态 / 跳转胶囊。
class _TrackBadges extends StatelessWidget {
  const _TrackBadges();

  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [_QualityPill(), _ChorusPill()],
    );
  }
}

/// 进度条下方居中的音质标签，点开选择。只列出这首歌提供的档位。
class _QualityPill extends StatelessWidget {
  const _QualityPill();

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final player = PlayerScope.of(context);
    final q = player.quality;
    final label = [
      if (q != null) q.label else if (player.isLoading) '加载中' else '音质',
      if (player.trial != null) '试听',
    ].join(' · ');
    return Material(
      color: m != null ? scheme.primaryContainer : Colors.white.withValues(alpha: 0.12),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: player.qualities.isEmpty ? null : () => showQualitySheet(context),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: m != null ? 11 : 10, vertical: m != null ? 4 : 3),
          child: Text(
            label,
            style: TextStyle(
              fontSize: m != null ? 11.5 : 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: m != null ? scheme.primary : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }
}

/// 高潮状态与一键跳转胶囊：未到高潮时显示下一段高潮时间，进入高潮段落后点亮为高潮高亮色。
class _ChorusPill extends StatelessWidget {
  const _ChorusPill();

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.maybeOf(context)?.settings;
    if (settings == null) return _buildPill(context, enabled: true, customColor: null);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildPill(
        context,
        enabled: settings.showChorusHighlight,
        customColor: settings.chorusColor,
      ),
    );
  }

  Widget _buildPill(
    BuildContext context, {
    required bool enabled,
    required Color? customColor,
  }) {
    if (!enabled) return const SizedBox.shrink();
    final player = PlayerScope.ticking(context);
    if (player.chorusTrackSegments.isEmpty) return const SizedBox.shrink();
    final target = player.nextOrFirstChorus;
    if (target == null) return const SizedBox.shrink();

    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final chorusColor = ChorusPalette.resolve(
      custom: customColor,
      primary: m != null ? scheme.primary : Colors.white,
      brightness: m != null ? brightness : Brightness.dark,
    );
    final inChorus = player.isInChorus;
    final windowStart = player.trial?.start ?? Duration.zero;
    final rawOffset = target.start - windowStart;
    final displayStart = rawOffset < Duration.zero ? Duration.zero : rawOffset;
    final label = inChorus ? '高潮' : '高潮 ${formatDuration(displayStart)}';

    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: '跳至高潮',
        child: Material(
          color: chorusColor.withValues(alpha: inChorus ? (m != null ? 0.20 : 0.24) : (m != null ? 0.11 : 0.15)),
          shape: StadiumBorder(
            side: BorderSide(
              color: chorusColor.withValues(alpha: inChorus ? 0.45 : 0.22),
              width: 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: player.seekToChorus,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m != null ? 10 : 9,
                vertical: m != null ? 4 : 3,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(
                    Icons.graphic_eq_rounded,
                    size: m != null ? 13 : 12.5,
                    color: chorusColor,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: m != null ? 11.5 : 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: chorusColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final miuix = m != null;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final player = PlayerScope.of(context);
    final mode = player.playMode;
    final radio = player.isRadio;
    final (IconData icon, String label) = switch (mode) {
      PlayMode.list when radio => (Icons.all_inclusive_rounded, '无限播放'),
      PlayMode.list => (Icons.repeat_rounded, mode.label),
      PlayMode.shuffle => (Icons.shuffle_rounded, mode.label),
      PlayMode.one => (Icons.repeat_one_rounded, mode.label),
    };
    final secondaryColor = miuix ? m.summary : Colors.white70;
    final primaryIconColor = miuix ? scheme.onSurface : Colors.white;
    final skipBg = scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06);

    Widget skipButton({
      required IconData icon,
      required VoidCallback onPressed,
      required String tooltip,
    }) {
      if (!miuix) {
        return RoundIconButton(
          icon: icon,
          onPressed: onPressed,
          tooltip: tooltip,
          color: Colors.white,
          size: compact ? 48 : 60,
          iconSize: compact ? 32 : 40,
        );
      }
      final shape = miuixSquircle(compact ? 14 : 18);
      return Tooltip(
        message: tooltip,
        child: PressScale(
          child: SizedBox.square(
            dimension: compact ? 42 : 54,
            child: Material(
              color: skipBg,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onPressed,
                customBorder: shape,
                child: AppIcon(icon, size: compact ? 26 : 32, color: primaryIconColor),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        RoundIconButton(
          icon: icon,
          onPressed: player.cyclePlayMode,
          tooltip: label,
          color: secondaryColor,
          size: compact ? 40 : (miuix ? 48 : 44),
          iconSize: compact ? 21 : (miuix ? 25 : 22),
        ),
        skipButton(icon: Icons.skip_previous_rounded, onPressed: player.previous, tooltip: '上一首'),
        PlayPauseButton(size: compact ? 50 : 76),
        skipButton(icon: Icons.skip_next_rounded, onPressed: player.next, tooltip: '下一首'),
        RoundIconButton(
          icon: Icons.queue_music_rounded,
          onPressed: () => showQueueSheet(context),
          tooltip: '播放列表',
          color: secondaryColor,
          size: compact ? 40 : (miuix ? 48 : 44),
          iconSize: compact ? 21 : (miuix ? 25 : 22),
        ),
      ],
    );
  }
}
