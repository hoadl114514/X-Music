import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../app/orientation.dart';
import '../../app/player_display.dart';
import '../../data/models.dart';
import '../../state/account_controller.dart';
import '../../state/player_controller.dart';
import '../../theme/app_theme.dart';

import '../../theme/highlight_color.dart';
import '../../widgets/copy_sheet.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/flow_background.dart';
import '../../widgets/image_viewer.dart';
import '../../widgets/motion.dart';
import '../../widgets/round_icon_button.dart';
import '../../widgets/share.dart';
import '../listen_together_page.dart';
import '../music/nav.dart';
import 'lyrics_view.dart';
import 'player_controls.dart';
import 'song_menu.dart';
import 'song_wiki_view.dart';

/// 从底部滑出的页面路由。
Route<void> slideUpRoute(Widget page, {bool still = false}) => PageRouteBuilder<void>(
  transitionDuration: still ? Duration.zero : const Duration(milliseconds: 380),
  reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 300),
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
Future<void> openNowPlaying(BuildContext context, {bool showLyrics = false}) async {
  final services = AppScope.of(context);
  services.playerPages++;
  try {
    final page = NowPlayingPage(initialLyrics: showLyrics);
    await Navigator.of(context).push(
      slideUpRoute(
        Builder(
          builder: (context) => AnimatedTheme(
            data: PlayerTheme.of(context),
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppTheme.transition,
            curve: Curves.easeInOutCubic,
            child: page,
          ),
        ),
        still: MediaQuery.disableAnimationsOf(context),
      ),
    );
  } finally {
    services.playerPages--;
  }
}

/// 全屏播放页：竖屏为三页左右滑动（百科 ← 封面 → 歌词），横屏自动切换为左右分栏（左封面控制、右歌词/百科）。
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key, this.initialLyrics = false});

  final bool initialLyrics;

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  static const _hPad = EdgeInsets.symmetric(horizontal: 24);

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

  /// 持着细粒度进度的播放器，关页面时放开。
  PlayerController? _fineTicks;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(AccountScope.of(context).loadSavedSongs());
    final player = PlayerScope.read(context);
    if (player != _fineTicks) {
      _fineTicks?.releaseFineTicks();
      _fineTicks = player..holdFineTicks();
    }
  }

  Future<void> _goTo(int page) async {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(page);
    } else {
      await _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    AppOrientation.lockPortrait();
    _fineTicks?.releaseFineTicks();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final song = player.current;
    if (song == null) return Scaffold(backgroundColor: context.colors.background);

    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height && size.width >= 560;

    final controlsBlock = Padding(
      padding: _hPad,
      child: Column(
        children: [
          const SeekBar(center: _QualityPill()),
          const SizedBox(height: 12),
          _Controls(compact: size.width < 348),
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
                  padding: _hPad,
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
                        padding: _hPad,
                        child: _WikiPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                      Padding(
                        padding: _hPad,
                        child: _CoverPane(song: song, onTapCover: () => _goTo(_lyricsPage)),
                      ),
                      Padding(
                        padding: _hPad,
                        child: _LyricsPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ClipRect(
                  clipper: _ControlsClipper(clipBottom: _controlsHidden),
                  child: AnimatedAlign(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    heightFactor: _controlsHidden ? 0 : 1,
                    child: AnimatedOpacity(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      opacity: _controlsHidden ? 0 : 1,
                      // 收起时关掉 TickerMode：看不见的进度条不再跟着每 50ms 的进度重建。
                      child: IgnorePointer(
                        ignoring: _controlsHidden,
                        child: TickerMode(enabled: !_controlsHidden, child: controlsBlock),
                      ),
                    ),
                  ),
                ),
                // 在一起听房间里时显示一起听条。不在房间时，封面页留一段空白方便拇指按；
                // 百科页和歌词页没有播放控制，不留空白，内容一直铺到底。
                ListenTogetherBar(idleGap: _controlsHidden ? 0 : ListenTogetherBar.defaultIdleGap),
              ],
            ),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: PlayerDisplay(
        settings: AppScope.of(context).settings,
        child: GestureDetector(
          // 歌词列表、进度条自己的拖动优先；这里只接空白处的快速下滑。
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 700) Navigator.of(context).maybePop();
          },
          child: FlowBackground(
            palette: player.palette,
            imageUrl: song.coverUrl,
            animate: player.isPlaying,
            child: body,
          ),
        ),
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

class _LandscapeBody extends StatelessWidget {
  const _LandscapeBody({required this.song, required this.showWiki, required this.onSelectWiki});

  final Song song;
  final bool showWiki;
  final ValueChanged<bool> onSelectWiki;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final playing = player.isPlaying;
    const iconColor = Colors.white70;
    const subtitleColor = Colors.white60;
    const radius = 12.0;
    final shadowAlpha = (playing ? 0.40 : 0.22);

    const lyrics = ShaderMask(
      shaderCallback: _fadeEdges,
      blendMode: BlendMode.dstIn,
      child: LyricsView(fontSize: 22, anchor: 0.35, depth: true),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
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
                    style: const TextStyle(fontSize: 13, color: subtitleColor),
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
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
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
                                  duration: MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 500),
                                  curve: playing ? Curves.easeOutBack : Curves.easeOutCubic,
                                  child: AnimatedContainer(
                                    duration: MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : const Duration(milliseconds: 500),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(radius),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: shadowAlpha),
                                          offset: Offset(0, playing ? 14 : 8),
                                          blurRadius: playing ? 28 : 14,
                                        ),
                                      ],
                                    ),
                                    child: _ChangingCover(song: song, radius: radius),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _TitleRow(song: song, large: true, compact: true),
                          const SizedBox(height: 6),
                          const SeekBar(center: _QualityPill()),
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
                        child: FadeThrough(
                          trigger: showWiki,
                          child: showWiki
                              ? ShaderMask(
                                  shaderCallback: _fadeEdges,
                                  blendMode: BlendMode.dstIn,
                                  child: SongWikiView(song: song),
                                )
                              : lyrics,
                        ),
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
    final trackColor = Colors.white.withValues(alpha: 0.12);
    final thumbColor = Colors.white.withValues(alpha: 0.22);
    const activeColor = Colors.white;
    const idleColor = Colors.white70;

    return DecoratedBox(
      decoration: ShapeDecoration(color: trackColor, shape: const StadiumBorder()),
      child: SizedBox(
        width: _slotWidth * 2 + _inset * 2,
        height: 30,
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              left: _inset + (showWiki ? _slotWidth : 0),
              top: _inset,
              bottom: _inset,
              width: _slotWidth,
              child: DecoratedBox(
                decoration: ShapeDecoration(color: thumbColor, shape: const StadiumBorder()),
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

class _TopBar extends StatelessWidget {
  const _TopBar({required this.controller, required this.onSelectPage, required this.onWiki});

  final PageController controller;
  final ValueChanged<int> onSelectPage;

  /// 「更多」里点「歌曲百科」：翻到百科页。
  final VoidCallback onWiki;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final queue = PlayerScope.of(context).queueTitle;
    return Column(
      children: [
        Row(
          children: [
            RoundIconButton(
              icon: Icons.keyboard_arrow_down_rounded,
              onPressed: Navigator.of(context).maybePop,
              tooltip: '收起',
              color: Colors.white,
            ),
            Expanded(
              child: Text(
                queue,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            RoundIconButton(
              icon: Icons.share_outlined,
              onPressed: () {
                final song = PlayerScope.read(context).current;
                if (song != null) shareSong(song);
              },
              tooltip: '分享',
              color: Colors.white,
            ),
            RoundIconButton(
              icon: Icons.more_horiz_rounded,
              onPressed: () => showSongMenu(context, onWiki: onWiki),
              tooltip: '更多',
              color: Colors.white,
            ),
          ],
        ),
        AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final page = controller.hasClients && controller.position.haveDimensions
                ? controller.page ?? controller.initialPage.toDouble()
                : controller.initialPage.toDouble();
            final selected = page.round();
            final position = MediaQuery.disableAnimationsOf(context) ? selected.toDouble() : page;
            return SizedBox(
              width: 216,
              child: Stack(
                children: [
                  Row(
                    children: [
                      for (final (i, label) in const ['百科', '封面', '歌词'].indexed)
                        Expanded(
                          child: Semantics(
                            selected: selected == i,
                            child: TextButton(
                              onPressed: () => onSelectPage(i),
                              style: TextButton.styleFrom(
                                foregroundColor: Color.lerp(
                                  Colors.white,
                                  Colors.white54,
                                  (position - i).abs().clamp(0.0, 1.0),
                                ),
                              ),
                              child: Text(label),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Positioned.fill(
                    bottom: 4,
                    child: IgnorePointer(
                      child: Align(
                        alignment: AlignmentDirectional(position - 1, 1),
                        child: FractionallySizedBox(
                          widthFactor: 1 / 3,
                          child: Center(
                            heightFactor: 1,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              ),
                              child: const SizedBox.square(dimension: 6),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 在同一个 Hero 内淡入下一首封面，避免切歌期间出现重复的 Hero 标签。
class _ChangingCover extends StatelessWidget {
  const _ChangingCover({required this.song, required this.radius});

  final Song song;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cover = CoverArt(
      key: ValueKey(song.id),
      palette: song.palette,
      seed: song.id,
      imageUrl: song.coverUrl,
      radius: radius,
    );
    if (MediaQuery.disableAnimationsOf(context)) return cover;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 360),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: cover,
    );
  }
}

class _CoverPane extends StatelessWidget {
  const _CoverPane({required this.song, required this.onTapCover});

  final Song song;
  final VoidCallback onTapCover;

  @override
  Widget build(BuildContext context) {
    final playing = PlayerScope.of(context).isPlaying;

    const radius = AppRadius.cover;
    final shadowAlpha = (playing ? 0.45 : 0.25);

    return Column(
      children: [
        Expanded(
          child: Center(
            child: Padding(
              padding: EdgeInsets.zero,
              child: GestureDetector(
                onTap: onTapCover,
                onLongPress: song.coverUrl == null
                    ? null
                    : () => ImageViewerPage.open(context, song.coverUrl!, title: song.title),
                child: Hero(
                  tag: 'now-playing-cover',
                  child: AnimatedScale(
                    // 暂停时封面缩小一点，播放时弹回。
                    scale: playing ? 1 : 0.86,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 500),
                    curve: playing ? Curves.easeOutBack : Curves.easeOutCubic,
                    child: AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 500),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(radius),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: shadowAlpha),
                            offset: Offset(0, playing ? 18 : 8),
                            blurRadius: playing ? 40 : 20,
                          ),
                        ],
                      ),
                      child: _ChangingCover(song: song, radius: radius),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ...[const SizedBox(height: 16), _TitleRow(song: song, large: true)],
      ],
    );
  }
}

class _MiniHeader extends StatelessWidget {
  const _MiniHeader({required this.song, required this.onTap, this.viewable = false});

  final Song song;
  final VoidCallback onTap;
  final bool viewable;

  @override
  Widget build(BuildContext context) {
    Widget cover = CoverArt(
      palette: song.palette,
      seed: song.id,
      imageUrl: song.coverUrl,
      radius: 6,
      shadow: AppShadows.medium,
    );
    if (viewable) {
      cover = ViewableImage(url: song.coverUrl, title: song.title, child: cover);
    }
    final row = Row(
      children: [
        SizedBox.square(dimension: 52, child: cover),
        const SizedBox(width: 12),
        Expanded(child: _TitleRow(song: song, large: false)),
      ],
    );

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
    return Column(
      children: [
        const SizedBox(height: 4),
        _MiniHeader(song: song, onTap: onTapHeader, viewable: true),
        const SizedBox(height: 8),
        const Expanded(
          child: ShaderMask(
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
    return Column(
      children: [
        const SizedBox(height: 4),
        _MiniHeader(song: song, onTap: onTapHeader),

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
    final scheme = Theme.of(context).colorScheme;
    final saved = large && AccountScope.of(context).isSaved(song.id);
    const titleColor = Colors.white;
    const artistColor = Colors.white60;
    const iconColor = Colors.white;

    return Row(
      children: [
        Expanded(
          // 长按歌名 / 歌手选择复制哪个。
          child: FadeThrough(
            trigger: song.id,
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
                      fontSize: large ? (compact ? 18 : 22) : 17,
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
                        fontSize: large ? (compact ? 13 : 16) : 13,
                        color: artistColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 已收藏时仍可点开面板，继续添加到其他歌单。
        // 百科页和歌词页没有下面的播放控制，换成上一首、播放、下一首。
        if (large) ...[
          RoundIconButton(
            icon: saved ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
            tooltip: saved ? '已收藏，管理歌单' : '收藏到歌单',
            color: saved ? scheme.primary : iconColor,
            size: compact ? 40 : 42,
            iconSize: compact ? 24 : 25,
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

/// 进度条下方居中的音质标签，点开选择。只列出这首歌提供的档位。
class _QualityPill extends StatelessWidget {
  const _QualityPill();

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final q = player.quality;
    final label = [
      if (q != null) q.label else if (player.isLoading) '加载中' else '音质',
      if (player.trial != null) '试听',
    ].join(' · ');
    final quality = Material(
      color: Colors.white.withValues(alpha: 0.12),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: player.qualities.isEmpty
            ? () {
                player.ensureQualities();
                AppScope.toast('正在获取可选音质，请稍后再点');
              }
            : () => showQualitySheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: Colors.white70,
            ),
          ),
        ),
      ),
    );
    return Row(mainAxisSize: MainAxisSize.min, children: [quality, const _HighlightPill()]);
  }
}

class _HighlightPill extends StatelessWidget {
  const _HighlightPill();

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.ticking(context);
    if (!player.showHighlightPill || player.highlights.isEmpty) return const SizedBox.shrink();
    final active = player.inHighlight;
    final color = player.highlightColor ?? coverHighlight(context, player.palette);
    final foreground = color.computeLuminance() > 0.35 ? Colors.black : Colors.white;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: '跳到下一段高潮',
        child: Material(
          color: active ? color : color.withValues(alpha: 0.16),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: player.seekHighlight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    active ? Icons.equalizer_rounded : Icons.bolt_rounded,
                    size: 14,
                    color: active ? foreground : color,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    active ? '高潮中' : '跳高潮',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: active ? foreground : color,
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
    final player = PlayerScope.of(context);
    final mode = player.playMode;
    final radio = player.isRadio;
    final (IconData icon, String label) = switch (mode) {
      PlayMode.list when radio => (Icons.all_inclusive_rounded, '无限播放'),
      PlayMode.list => (Icons.repeat_rounded, mode.label),
      PlayMode.shuffle => (Icons.shuffle_rounded, mode.label),
      PlayMode.one => (Icons.repeat_one_rounded, mode.label),
    };
    const secondaryColor = Colors.white70;

    Widget skipButton({
      required IconData icon,
      required VoidCallback onPressed,
      required String tooltip,
    }) {
      return RoundIconButton(
        icon: icon,
        onPressed: onPressed,
        tooltip: tooltip,
        // 一起听房间控制切歌时变暗，点按时提示原因。
        color: player.controlsLocked ? Colors.white38 : Colors.white,
        size: compact ? 48 : 60,
        iconSize: compact ? 32 : 40,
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
          size: compact ? 40 : 44,
          iconSize: compact ? 21 : 22,
        ),
        skipButton(icon: Icons.skip_previous_rounded, onPressed: player.previous, tooltip: '上一首'),
        PlayPauseButton(size: compact ? 50 : 76),
        skipButton(icon: Icons.skip_next_rounded, onPressed: player.next, tooltip: '下一首'),
        RoundIconButton(
          icon: Icons.queue_music_rounded,
          onPressed: () => showQueueSheet(context),
          tooltip: '播放列表',
          color: secondaryColor,
          size: compact ? 40 : 44,
          iconSize: compact ? 21 : 22,
        ),
      ],
    );
  }
}
