import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app.dart';
import '../pages/listen_together_page.dart';
import '../pages/now_playing/now_playing_page.dart';
import '../state/player_controller.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import '../widgets/backdrop_color.dart';
import '../widgets/cover_art.dart';
import '../widgets/miuix_glass.dart';
import '../widgets/like_button.dart';
import '../widgets/motion.dart';
import '../widgets/round_icon_button.dart';

/// 底部迷你播放条，参考 Spotify：悬浮圆角卡片，底色取自封面，底边是一条细进度线。
///
/// 点歌曲信息进入播放页。在歌曲信息上左滑切下一首，右滑切上一首，滑动时旁边露出那首歌。
/// 队列为空时不显示。
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key});

  /// 卡片高度。
  static const double height = 64;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final song = player.current;
    if (song == null) return const SizedBox.shrink();

    // 用封面主色做种子生成一套 M3 配色，卡片取它的 primaryContainer，浅色 / 深色都协调。
    final m = context.miuix;
    final cover = coverScheme(backdropColorFor(player.palette), Theme.of(context).brightness);
    // Miuix：白色卡片（深色 #242424）带一层浅投影，按钮和进度用主题色，不取封面色。
    final scheme = context.scheme;
    // Miuix 开着毛玻璃时卡片半透明，模糊后面滚动的内容。
    final glass = m != null && m.blurNav;
    // 玻璃播放条的底由 [Glass] 画，卡片本身透明。
    final card = m == null ? cover.primaryContainer : (glass ? Colors.transparent : m.card);
    final fg = m == null ? cover.onPrimaryContainer : scheme.onSurface;
    final accent = m == null ? cover.primary : scheme.primary;
    final onAccent = m == null ? cover.onPrimary : scheme.onPrimary;
    // 开始放歌时播放条从下方滑入。
    return Entrance(
      index: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: _WithListeners(
          ring: m?.card ?? card,
          background: accent,
          foreground: onAccent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            height: height,
            decoration: ShapeDecoration(
              color: card,
              shape: m == null
                  ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.panel))
                  : const RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.card)),
                    ),
              shadows: m == null
                  ? null
                  : [BoxShadow(color: m.popupShadow, blurRadius: 16, offset: const Offset(0, 4))],
            ),
            clipBehavior: Clip.antiAlias,
            child: _Glass(
              enabled: glass,
              child: Stack(
                // 撑满卡片高度，歌曲信息和按钮在卡片里垂直居中。
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8, right: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SwipeToSkip(
                            current: song,
                            previous: player.peekPrevious,
                            next: player.peekNext,
                            onPrevious: () => player.previous(restart: false),
                            onNext: player.next,
                            onTap: () => openNowPlaying(context),
                            color: fg,
                          ),
                        ),
                        RoundIconButton(
                          icon: Icons.lyrics_outlined,
                          onPressed: () => openNowPlaying(context, showLyrics: true),
                          tooltip: '歌词',
                          size: 40,
                          iconSize: 22,
                          color: fg,
                        ),
                        LikeButton(songId: song.id, color: fg),
                        RoundIconButton(
                          icon: player.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          onPressed: player.toggle,
                          tooltip: player.isPlaying ? '暂停' : '播放',
                          size: 44,
                          iconSize: 28,
                          filled: true,
                          background: accent,
                          color: onAccent,
                        ),
                      ],
                    ),
                  ),
                  Positioned(left: 16, right: 16, bottom: 0, child: _ProgressLine(color: accent)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [enabled] 时是 miuix 悬浮栏的玻璃材质（模糊 + 混色 + 高光描边）。卡片自己负责裁剪成圆角。
class _Glass extends StatelessWidget {
  const _Glass({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => enabled
      ? Glass(
          shape: const RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.card)),
          ),
          material: GlassMaterial.bar(context),
          stroke: GlassStroke.middle(context),
          child: child,
        )
      : child;
}

/// 在一起听房间里时，在播放条左上边缘叠一排成员头像。
class _WithListeners extends StatelessWidget {
  const _WithListeners({
    required this.child,
    required this.ring,
    required this.background,
    required this.foreground,
  });

  final Widget child;
  final Color ring;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final listen = AppScope.of(context).listen;
    return ListenableBuilder(
      listenable: listen,
      child: child,
      builder: (context, child) => Stack(
        clipBehavior: Clip.none,
        children: [
          child!,
          if (listen.active && listen.users.isNotEmpty)
            Positioned(
              left: 10,
              top: -10,
              child: IgnorePointer(
                child: Tooltip(
                  message: '一起听',
                  child: MemberAvatars(
                    users: listen.users,
                    size: 22,
                    ring: ring,
                    background: background,
                    foreground: foreground,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 悬浮在页面内容上方的底部区域：迷你播放条，以及可选的底部导航。
///
/// 背景是从透明到页面底色的渐变，内容可以滚到它下面。
/// 搭配 `Scaffold(extendBody: true)` 使用，滚动内容底部用 [floatingBarsInset] 留白。
class FloatingBottomBar extends StatelessWidget {
  const FloatingBottomBar({super.key, this.navigation});

  /// 播放条下方的导航栏。为空时只有播放条，并自己处理底部安全区。
  final Widget? navigation;

  @override
  Widget build(BuildContext context) {
    final nav = navigation;
    final end = context.scheme.surface;
    // 二级页面没有导航栏：播放条离屏幕底边（手势条）再抬高一点。
    final content = nav == null
        ? const SafeArea(
            top: false,
            minimum: EdgeInsets.only(bottom: 12),
            child: Padding(padding: EdgeInsets.only(bottom: 8), child: PlayerBar()),
          )
        : Column(mainAxisSize: MainAxisSize.min, children: [const PlayerBar(), nav]);
    // Miuix 的底栏自己半透明并模糊后面的内容。外面再铺一层渐变的话，
    // 模糊的就是已经被盖成接近不透明的底色，毛玻璃看不出来，所以这里不铺。
    if (nav != null && context.miuix != null) return content;
    // 渐变铺在播放条和导航栏后面一整块，从透明过渡到页面底色。
    // 两者之间不再有一截不透明的底色，看不出黑边。
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            end.withValues(alpha: 0),
            end.withValues(alpha: 0.7),
            end.withValues(alpha: 0.9),
          ],
          stops: const [0, 0.45, 1],
        ),
      ),
      child: content,
    );
  }
}

/// 页面延伸到 [FloatingBottomBar] 下方时，滚动内容底部要留出的高度。
///
/// `Scaffold(extendBody: true)` 会把底栏高度算进 body 的 MediaQuery 底部 padding。
/// 不传 padding 的 ListView 会自动留出这段距离，其他滚动视图要手动加上。
double floatingBarsInset(BuildContext context) => MediaQuery.paddingOf(context).bottom;

/// Miuix 风格下顶栏悬浮在内容上方（滚动时内容从毛玻璃顶栏下面穿过），
/// 主框架把顶栏高度放进 MediaQuery 的顶部 padding，滚动内容顶部要留出这段距离。
/// Material 3 风格下顶栏不悬浮，这里是 0。
double topBarsInset(BuildContext context) => MediaQuery.paddingOf(context).top;

/// 卡片底边的细进度线，只显示不响应手势（拖动进度到播放页里操作）。
/// 迷你播放条底部的进度线。自己订阅进度，播放时只重建这一小块。
class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.maybeOf(context)?.settings;
    if (settings == null) return _buildLine(context, showChorus: true, customColor: null);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildLine(
        context,
        showChorus: settings.showChorusHighlight,
        customColor: settings.chorusColor,
      ),
    );
  }

  Widget _buildLine(
    BuildContext context, {
    required bool showChorus,
    required Color? customColor,
  }) {
    final player = PlayerScope.ticking(context);
    final fraction = player.progress.clamp(0.0, 1.0);
    final segments = showChorus
        ? player.chorusTrackSegments
        : const <({double start, double end})>[];
    final chorusColor = ChorusPalette.resolve(
      custom: customColor,
      primary: color,
      brightness: Theme.of(context).brightness,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(1),
      child: SizedBox(
        height: 3,
        width: double.infinity,
        child: CustomPaint(
          painter: _ProgressLinePainter(
            progress: fraction,
            color: color,
            chorusColor: chorusColor,
            segments: segments,
          ),
        ),
      ),
    );
  }
}

class _ProgressLinePainter extends CustomPainter {
  const _ProgressLinePainter({
    required this.progress,
    required this.color,
    required this.chorusColor,
    required this.segments,
  });

  final double progress;
  final Color color;
  final Color chorusColor;
  final List<({double start, double end})> segments;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final full = Offset.zero & size;
    canvas.drawRect(full, Paint()..color = color.withValues(alpha: 0.2));

    final unplayedChorus = chorusColor.withValues(alpha: 0.36);
    for (final seg in segments) {
      final sx = size.width * seg.start;
      final ex = size.width * seg.end;
      if (ex > sx) {
        canvas.drawRect(Rect.fromLTRB(sx, 0, ex, size.height), Paint()..color = unplayedChorus);
      }
    }

    final playedW = size.width * progress;
    if (playedW > 0) {
      canvas.drawRect(Rect.fromLTRB(0, 0, playedW, size.height), Paint()..color = color);
      for (final seg in segments) {
        final sx = size.width * seg.start;
        final ex = size.width * seg.end < playedW ? size.width * seg.end : playedW;
        if (ex > sx) {
          canvas.drawRect(Rect.fromLTRB(sx, 0, ex, size.height), Paint()..color = chorusColor);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ProgressLinePainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.chorusColor != chorusColor ||
      old.segments != segments;
}

/// 迷你播放条里的一首歌：封面 + 歌名 + 歌手。[hero] 只给当前这首，和播放页的封面衔接。
class _SongInfo extends StatelessWidget {
  const _SongInfo({required this.song, required this.color, this.hero = false});

  final Song song;
  final Color color;
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final cover = CoverArt(
      palette: song.palette,
      seed: song.id,
      imageUrl: song.coverUrl,
      radius: AppRadius.small,
    );
    return Row(
      children: [
        SizedBox.square(
          dimension: 48,
          child: hero ? Hero(tag: 'now-playing-cover', child: cover) : cover,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: color),
              ),
              const SizedBox(height: 1),
              Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: color.withValues(alpha: 0.72)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 水平滑动切歌，和主流播放器一致：左滑（手指向左）切下一首，右滑切上一首。
///
/// 当前这首跟手移动，旁边露出上一首 / 下一首的信息；松手时滑够距离或速度够快，
/// 就滑到底再切歌，否则回弹。没有上一首 / 下一首时拉起来有阻尼，也不会切。
class _SwipeToSkip extends StatefulWidget {
  const _SwipeToSkip({
    required this.current,
    required this.previous,
    required this.next,
    required this.onPrevious,
    required this.onNext,
    required this.onTap,
    required this.color,
  });

  final Song current;
  final Color color;
  final Song? previous;
  final Song? next;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onTap;

  @override
  State<_SwipeToSkip> createState() => _SwipeToSkipState();
}

class _SwipeToSkipState extends State<_SwipeToSkip> with SingleTickerProviderStateMixin {
  /// 触发切歌的最小滑动比例（相对宽度）。
  static const _fraction = 0.3;

  /// 触发切歌的最小甩动速度（逻辑像素/秒）。
  static const _velocity = 600.0;

  /// 两首歌之间的间隔。
  static const _gap = 24.0;

  late final _offset = AnimationController.unbounded(vsync: this);
  double _width = 0;

  /// 已经滑出去、等新歌顶上来的方向（-1 下一首，1 上一首）。
  int _committed = 0;

  /// 切歌没生效时把卡片滑回来的计时器。
  Timer? _fallback;

  @override
  void didUpdateWidget(_SwipeToSkip old) {
    super.didUpdateWidget(old);
    // 歌换好了：新的当前歌就是刚才露出来的那首，直接归位，看起来是连续的。
    if (old.current.id != widget.current.id) {
      _fallback?.cancel();
      _committed = 0;
      _offset.value = 0;
    }
  }

  @override
  void dispose() {
    _fallback?.cancel();
    _offset.dispose();
    super.dispose();
  }

  /// 没有可切的歌时，拉动有阻尼（只走三分之一）。
  void _onUpdate(DragUpdateDetails d) {
    if (_committed != 0) return;
    final delta = d.primaryDelta ?? 0;
    final dx = _offset.value + delta;
    final blocked =
        (dx < 0 && widget.next == null && !_canFetchNext) || (dx > 0 && widget.previous == null);
    _offset.value = _offset.value + (blocked ? delta / 3 : delta);
  }

  /// 私人 FM 放到最后一首时下一首还没取到（next 为 null），但按下一首会去取，照样让切。
  bool get _canFetchNext => PlayerScope.read(context).isRadio;

  Future<void> _onEnd(DragEndDetails d) async {
    if (_committed != 0) return;
    final dx = _offset.value;
    final v = d.primaryVelocity ?? 0;
    final span = _width + _gap;
    final toNext = (dx <= -_width * _fraction || v <= -_velocity) && dx < 0;
    final toPrevious = (dx >= _width * _fraction || v >= _velocity) && dx > 0;
    if (toNext && (widget.next != null || _canFetchNext)) {
      _committed = -1;
      unawaited(HapticFeedback.selectionClick());
      await _offset.animateTo(
        -span,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
      widget.onNext();
    } else if (toPrevious && widget.previous != null) {
      _committed = 1;
      unawaited(HapticFeedback.selectionClick());
      await _offset.animateTo(
        span,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
      widget.onPrevious();
    } else {
      _settle();
      return;
    }
    // 切歌没生效（例如私人 FM 没取到新歌）：过一会儿还在原来那首就滑回来。
    final from = widget.current.id;
    _fallback?.cancel();
    _fallback = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && _committed != 0 && widget.current.id == from) {
        _committed = 0;
        _settle();
      }
    });
  }

  void _settle() =>
      _offset.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        _width = c.maxWidth;
        final span = _width + _gap;
        Widget panel(Song song, double shift, {bool hero = false}) => Positioned(
          left: shift,
          width: _width,
          top: 0,
          bottom: 0,
          child: _SongInfo(song: song, hero: hero, color: widget.color),
        );
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap,
          onHorizontalDragStart: (_) {
            if (_committed == 0) _offset.stop();
          },
          onHorizontalDragUpdate: _onUpdate,
          onHorizontalDragEnd: _onEnd,
          onHorizontalDragCancel: () {
            if (_committed == 0) _settle();
          },
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _offset,
              builder: (context, _) {
                final dx = _offset.value;
                final prev = widget.previous;
                final next = widget.next;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 只在露出来时才建旁边那首，平时不多画。
                    if (dx > 0 && prev != null) panel(prev, dx - span),
                    panel(widget.current, dx, hero: true),
                    if (dx < 0 && next != null) panel(next, dx + span),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

final _coverSchemes = <(int, Brightness), ColorScheme>{};

/// 以封面主色为种子的 M3 配色。按颜色缓存，切歌回到听过的封面不用重新算。
ColorScheme coverScheme(Color seed, Brightness brightness) {
  if (_coverSchemes.length > 64) _coverSchemes.clear();
  return _coverSchemes.putIfAbsent(
    (seed.toARGB32(), brightness),
    () => ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    ),
  );
}
