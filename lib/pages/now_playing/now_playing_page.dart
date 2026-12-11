import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../data/models.dart';
import '../music/nav.dart';
import '../../state/player_controller.dart';
import '../../theme/app_theme.dart';
import '../listen_together_page.dart';
import '../../widgets/copy_sheet.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/flow_background.dart';
import '../../widgets/image_viewer.dart';
import '../../state/account_controller.dart';
import '../../widgets/round_icon_button.dart';
import '../../widgets/share.dart';
import 'lyrics_view.dart';
import 'player_controls.dart';
import 'song_menu.dart';
import 'song_wiki_view.dart';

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
Future<void> openNowPlaying(BuildContext context, {bool showLyrics = false}) =>
    Navigator.of(context).push(
      slideUpRoute(
        // 播放页保持原来的沉浸式暗色，不跟主界面的浅色 / 动态取色走。
        Theme(
          data: _immersive,
          child: NowPlayingPage(initialLyrics: showLyrics),
        ),
      ),
    );

final _immersive = AppTheme.immersive();

/// 全屏播放页：流光背景，中间三页左右滑动：歌词 ← 封面 → 百科（默认停在封面，
/// 右滑看歌词，左滑看百科），下方控制区三页共用。下滑收起。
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

  @override
  void initState() {
    super.initState();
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
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final song = player.current;
    if (song == null) return Scaffold(backgroundColor: context.colors.background);

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        // 歌词列表、进度条自己的拖动优先；这里只接空白处的快速下滑。
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 700) Navigator.of(context).maybePop();
        },
        child: FlowBackground(
          palette: player.palette,
          imageUrl: song.coverUrl,
          child: SafeArea(
            // 左右留白放在每一页里面而不是整个页面外面：PageView 占满屏宽，
            // 滑动时页面从屏幕边缘进出，不会在留白处被切出一道硬边。
            child: Column(
              children: [
                Padding(
                  padding: _hPad,
                  child: _TopBar(pages: _pages, onPage: _goTo),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    children: [
                      Padding(
                        padding: _hPad,
                        child: _WikiPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                      Padding(
                        padding: _hPad,
                        child: _CoverPane(
                          song: song,
                          onTapCover: () => _goTo(_lyricsPage),
                          onTapLyric: () => _goTo(_lyricsPage),
                        ),
                      ),
                      Padding(
                        padding: _hPad,
                        child: _LyricsPane(song: song, onTapHeader: () => _goTo(_coverPage)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 封面页：完整的进度条和播放控制；歌词页、百科页：收成底部一条毛玻璃浮条。
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _controlsHidden
                        ? const Padding(
                            key: ValueKey('dock'),
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: _ControlDock(),
                          )
                        : const Padding(
                            key: ValueKey('full'),
                            padding: _hPad,
                            child: Column(
                              children: [
                                SeekBar(center: _QualityPill()),
                                SizedBox(height: 14),
                                _Controls(),
                              ],
                            ),
                          ),
                  ),
                ),
                // 在一起听房间里时显示一起听条。不在房间时，封面页留一段空白方便拇指按；
                // 百科页和歌词页没有播放控制，不留空白，内容一直铺到底。
                ListenTogetherBar(idleGap: _controlsHidden ? 12 : ListenTogetherBar.defaultIdleGap),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部的「百科 / 歌曲 / 歌词」分段切换（Miuix 胶囊）：白色滑块跟着左右滑动的进度走，点哪段翻到哪页。
/// 段的顺序和页面左右顺序一致。
class _SegmentTabs extends StatelessWidget {
  const _SegmentTabs({required this.controller, required this.onTap});

  static const _labels = ['百科', '歌曲', '歌词'];
  static const _w = 50.0;

  final PageController controller;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return PlayerGlass(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final page = controller.hasClients && controller.position.haveDimensions
                ? controller.page ?? controller.initialPage.toDouble()
                : controller.initialPage.toDouble();
            return SizedBox(
              width: _w * _labels.length,
              height: 30,
              child: Stack(
                children: [
                  Positioned(
                    left: page.clamp(0.0, _labels.length - 1.0) * _w,
                    top: 0,
                    bottom: 0,
                    width: _w,
                    child: const DecoratedBox(
                      decoration: ShapeDecoration(color: Color(0xEBFFFFFF), shape: StadiumBorder()),
                    ),
                  ),
                  Row(
                    children: [
                      for (final (i, label) in _labels.indexed)
                        Semantics(
                          button: true,
                          selected: page.round() == i,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onTap(i),
                            child: SizedBox(
                              width: _w,
                              child: Center(
                                child: Text(
                                  label,
                                  // 段宽是固定的，系统字体调大时最多放大一点，不撑出段外。
                                  textScaler: MediaQuery.textScalerOf(context)
                                      .clamp(maxScaleFactor: 1.15),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color.lerp(
                                      Colors.white70,
                                      const Color(0xFF1A1A1A),
                                      (1 - (page - i).abs()).clamp(0.0, 1.0),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.pages, required this.onPage});

  final PageController pages;

  /// 翻到第几页（分段切换、「更多」里的「歌曲百科」）。
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          RoundIconButton(
            icon: Icons.keyboard_arrow_down_rounded,
            onPressed: Navigator.of(context).maybePop,
            tooltip: '收起',
            color: Colors.white,
            iconSize: 30,
          ),
          // 和右边两个按钮等宽，让分段切换居中。
          const SizedBox(width: 40),
          Expanded(
            // 窄屏或系统字体调大时整体缩小，不压到两边的按钮。
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: _SegmentTabs(controller: pages, onTap: onPage),
              ),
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
            iconSize: 22,
          ),
          RoundIconButton(
            icon: Icons.more_horiz_rounded,
            onPressed: () =>
                showSongMenu(context, onWiki: () => onPage(_NowPlayingPageState._wikiPage)),
            tooltip: '更多',
            color: Colors.white,
            iconSize: 24,
          ),
        ],
      ),
    );
  }
}

/// 封面页：大封面、歌名歌手、当前歌词条。点封面或歌词条、向左滑切到歌词。
class _CoverPane extends StatelessWidget {
  const _CoverPane({required this.song, required this.onTapCover, required this.onTapLyric});

  final Song song;
  final VoidCallback onTapCover;
  final VoidCallback onTapLyric;

  @override
  Widget build(BuildContext context) {
    final playing = PlayerScope.of(context).isPlaying;
    return Column(
      children: [
        Expanded(
          child: Center(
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
                  duration: const Duration(milliseconds: 500),
                  curve: playing ? Curves.easeOutBack : Curves.easeOutCubic,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    // 投影用普通圆角矩形画：和超椭圆的轮廓差别被模糊掉，看不出来。
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(_coverRadius),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: playing ? 0.4 : 0.22),
                          offset: Offset(0, playing ? 20 : 8),
                          blurRadius: playing ? 44 : 20,
                        ),
                      ],
                    ),
                    child: ClipRSuperellipse(
                      borderRadius: const BorderRadius.all(Radius.circular(_coverRadius)),
                      child: CoverArt(
                        palette: song.palette,
                        seed: song.id,
                        imageUrl: song.coverUrl,
                        radius: 0,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _TitleRow(song: song, large: true),
        const SizedBox(height: 14),
        _LyricStrip(onTap: onTapLyric),
      ],
    );
  }
}

const double _coverRadius = 26;

/// 封面页歌名下面的「当前歌词」条：显示正在唱的一行（和翻译），点它进歌词页。
class _LyricStrip extends StatelessWidget {
  const _LyricStrip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.ticking(context);
    final lines = player.lyrics.lines;
    String text;
    String? sub;
    if (lines.isEmpty) {
      text = player.lyricsLoading ? '歌词加载中…' : '暂无歌词';
    } else {
      final i = player.activeLyricIndex;
      final line = lines[i < 0 ? 0 : i];
      text = i < 0 ? '♪' : line.text.trim();
      if (text.isEmpty) text = '♪';
      final t = line.translation?.trim();
      if (i >= 0 && t != null && t.isNotEmpty) sub = t;
    }
    return PlayerGlass(
      radius: 16,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 54,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                const Icon(Icons.lyrics_outlined, size: 18, color: Colors.white54),
                const SizedBox(width: 10),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    layoutBuilder: (current, previous) =>
                        Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                    child: Column(
                      key: ValueKey('$text|$sub'),
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        if (sub != null)
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                      ],
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 20, color: Colors.white38),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌词页、百科页顶部：小封面和歌名，右边喜欢。点它回到封面页。
class _SmallHeader extends StatelessWidget {
  const _SmallHeader({required this.song, required this.onTap});

  final Song song;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 54,
            child: ViewableImage(
              url: song.coverUrl,
              title: song.title,
              child: ClipRSuperellipse(
                borderRadius: const BorderRadius.all(Radius.circular(14)),
                child: CoverArt(
                  palette: song.palette,
                  seed: song.id,
                  imageUrl: song.coverUrl,
                  radius: 0,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: _TitleRow(song: song, large: false)),
        ],
      ),
    );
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
        const SizedBox(height: 8),
        _SmallHeader(song: song, onTap: onTapHeader),
        const SizedBox(height: 8),
        const Expanded(
          child: ShaderMask(
            // 上下边缘淡出。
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
        const SizedBox(height: 8),
        _SmallHeader(song: song, onTap: onTapHeader),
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
  const _TitleRow({required this.song, required this.large});

  final Song song;
  final bool large;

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
                  style: TextStyle(fontSize: large ? 24 : 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                GestureDetector(
                  onTap: song.artists.isEmpty ? null : () => _openArtist(context),
                  child: Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: large ? 15 : 13, color: Colors.white60),
                  ),
                ),
              ],
            ),
          ),
        ),
        // 收藏（类 Spotify）：圆圈加号，已喜欢时是实心的勾；点开选「我喜欢的音乐」或其它歌单。
        _SaveButton(song: song, large: large),
      ],
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.song, required this.large});

  final Song song;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final liked = AccountScope.of(context).isLiked(song.id);
    return RoundIconButton(
      icon: liked ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
      tooltip: '收藏',
      color: liked ? context.colors.accent : Colors.white,
      size: large ? 48 : 42,
      iconSize: large ? 32 : 28,
      onPressed: () => showSaveSongSheet(context, song),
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
    return PlayerGlass(
      child: InkWell(
        onTap: player.qualities.isEmpty ? null : () => showQualitySheet(context),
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
  }
}

class _Controls extends StatelessWidget {
  const _Controls();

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
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        RoundIconButton(
          icon: icon,
          onPressed: () {
            player.cyclePlayMode();
            final next = player.playMode;
            AppScope.toast(next == PlayMode.list && radio ? '无限播放' : next.label);
          },
          tooltip: label,
          color: Colors.white70,
          size: 44,
          iconSize: 24,
        ),
        RoundIconButton(
          icon: Icons.skip_previous_rounded,
          onPressed: player.previous,
          tooltip: '上一首',
          color: Colors.white,
          size: 60,
          iconSize: 40,
        ),
        const PlayPauseButton(size: 78),
        RoundIconButton(
          icon: Icons.skip_next_rounded,
          onPressed: player.next,
          tooltip: '下一首',
          color: Colors.white,
          size: 60,
          iconSize: 40,
        ),
        RoundIconButton(
          icon: Icons.queue_music_rounded,
          onPressed: () => showQueueSheet(context),
          tooltip: '播放列表',
          color: Colors.white70,
          size: 44,
          iconSize: 24,
        ),
      ],
    );
  }
}

/// 歌词页、百科页底部的毛玻璃浮条：细进度条，下面时间、上一首、播放、下一首。
class _ControlDock extends StatelessWidget {
  const _ControlDock();

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    return PlayerGlass(
      radius: 26,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SeekBar(compact: true),
            Row(
              children: [
                const Expanded(child: PositionText()),
                RoundIconButton(
                  icon: Icons.skip_previous_rounded,
                  onPressed: player.previous,
                  tooltip: '上一首',
                  color: Colors.white,
                  size: 46,
                  iconSize: 32,
                ),
                const SizedBox(width: 12),
                const PlayPauseButton(size: 52),
                const SizedBox(width: 12),
                RoundIconButton(
                  icon: Icons.skip_next_rounded,
                  onPressed: player.next,
                  tooltip: '下一首',
                  color: Colors.white,
                  size: 46,
                  iconSize: 32,
                ),
                const Expanded(child: PositionText(remaining: true)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
