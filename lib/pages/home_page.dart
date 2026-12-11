import 'package:flutter/material.dart';

import '../app/app.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../shell/destinations.dart';
import '../shell/player_bar.dart';
import '../state/account_controller.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/cover_art.dart';
import '../widgets/miuix_widgets.dart';
import '../widgets/motion.dart';
import '../widgets/playlist_card.dart';
import 'library/library_page.dart';
import 'library/playlist_page.dart';
import 'library/song_actions.dart';
import 'login_page.dart';
import 'music/daily_songs_page.dart';
import 'now_playing/now_playing_page.dart';
import '../widgets/miuix_symbols.dart';

const _dailyPalette = [Color(0xFF3B2A4D), Color(0xFFB0605A), Color(0xFFE8B66B)];
const _likedPalette = [Color(0xFFE85A9A), Color(0xFF6A4BC4), Color(0xFF1F1A3A)];
const _fmPalette = [Color(0xFF1B1036), Color(0xFFE0367F), Color(0xFF29D3F0)];

/// 首页：每日推荐、我喜欢、私人 FM、根据你喜爱的歌曲推荐、推荐歌单。
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onNavigate});

  final ValueChanged<Destination> onNavigate;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final miuix = context.miuix != null;
    // Miuix 卡片默认左右留白 12dp，内容区文字缩进 16dp 后与 SmallTitle（28dp）对齐。
    final hPad = width < 600 ? (miuix ? 12.0 : 16.0) : 24.0;
    final account = AccountScope.of(context);

    return Scrollbar(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, (miuix ? 8 : 12) + topBarsInset(context), hPad, 0),
            sliver: SliverList.list(
              children: [
                // 首屏逐块入场：问候语、快捷卡片、推荐依次从下方滑上来。
                const Entrance(index: 0, child: _Greeting()),
                SizedBox(height: miuix ? 16 : 24),
                Entrance(
                  index: 1,
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final likedCard = _ShortcutCard(
                        title: '我喜欢的音乐',
                        subtitle: account.isLoggedIn
                            ? '${account.likedPlaylist?.trackCount ?? 0} 首'
                            : '登录后查看',
                        icon: Icons.favorite_rounded,
                        palette: _likedPalette,
                        seed: 'liked',
                        grouped: miuix,
                        // 「我喜欢」歌单的封面就是最近喜欢的第一首歌的封面。
                        imageUrl: account.likedPlaylist?.coverUrl,
                        fallbackImage: switch (account.likedPlaylist) {
                          final p? => playlistCoverFallback(context, p),
                          null => null,
                        },
                        onTap: () => switch (account.likedPlaylist) {
                          final p? => LibraryPage.openLiked(context, p),
                          null =>
                            account.isLoggedIn
                                ? onNavigate(Destination.library)
                                : LoginPage.open(context),
                        },
                      );
                      final dailyCard = _DailyCard(
                        key: ValueKey(account.profile?.userId),
                        grouped: miuix,
                      );
                      // Miuix：两个快捷入口收进同一张白色 / 深灰超椭圆卡片，中间细线分隔。
                      final shortcuts = miuix
                          ? MiuixGroupedCard(
                              dividerIndent: 84,
                              dividerEndIndent: 14,
                              children: [dailyCard, likedCard],
                            )
                          : Column(
                              children: [
                                dailyCard,
                                const SizedBox(height: 16),
                                likedCard,
                              ],
                            );
                      if (c.maxWidth < 760) {
                        return Column(
                          children: [
                            shortcuts,
                            SizedBox(height: miuix ? 12 : 16),
                            const _PersonalFmCard(),
                          ],
                        );
                      }
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: shortcuts),
                            SizedBox(width: miuix ? 12 : 20),
                            const Expanded(child: _PersonalFmCard()),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: miuix ? 20 : 32),
                // 登录状态变了（换号、退出）就重新拉推荐。
                Entrance(index: 2, child: _SongRcmdSection(key: ValueKey(account.profile?.userId))),
              ],
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, miuix ? 20 : 32, hPad, miuix ? 6 : 16),
            sliver: const SliverToBoxAdapter(child: _SectionTitle('推荐歌单')),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 32 + floatingBarsInset(context)),
            // 登录状态变了（换号、退出）就重新拉推荐。
            sliver: _RecommendedPlaylists(key: ValueKey(account.profile?.userId)),
          ),
        ],
      ),
    );
  }
}

class _RecommendedPlaylists extends StatefulWidget {
  const _RecommendedPlaylists({super.key});

  @override
  State<_RecommendedPlaylists> createState() => _RecommendedPlaylistsState();
}

class _RecommendedPlaylistsState extends State<_RecommendedPlaylists> {
  late Future<List<Playlist>> _future = _load();

  Future<List<Playlist>> _load() => AppScope.of(context).api.recommendPlaylists(limit: 12);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Playlist>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return SliverToBoxAdapter(
            child: TextButton(
              onPressed: () => setState(() {
                _future = _load();
              }),
              child: const Text('推荐加载失败，点击重试'),
            ),
          );
        }
        final list = snap.data;
        if (list == null) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        return SliverPlaylistGrid(playlists: list);
      },
    );
  }
}

/// 清空首页记住的推荐（测试用）。
@visibleForTesting
void resetHomeCaches() {
  _SongRcmdSectionState._cache = null;
  _SongRcmdSectionState._lastPage = 0;
}

/// 根据你喜爱的歌曲推荐：横向翻页，每列 3 首。手机上露出下一列的一角，宽屏一次显示几列并带翻页按钮。
class _SongRcmdSection extends StatefulWidget {
  const _SongRcmdSection({super.key});

  @override
  State<_SongRcmdSection> createState() => _SongRcmdSectionState();
}

class _SongRcmdSectionState extends State<_SongRcmdSection> {
  static const _perColumn = 3;
  static const _rowHeight = 76.0;
  static const _miuixRowHeight = 74.0;

  /// 上一次的推荐和翻到的列，按账号记住。离开首页再回来不重新拉（接口每次都会换一批），
  /// 只有点「换一批」、换账号或上次加载失败时才重新拉。
  static ({int? userId, Future<HomeFeed> future})? _cache;
  static var _lastPage = 0;

  late Future<HomeFeed> _future = _cached();
  PageController? _pages;

  int? get _userId => AccountScope.read(context).profile?.userId;

  Future<HomeFeed> _cached() {
    final c = _cache;
    if (c != null && c.userId == _userId) return c.future;
    _lastPage = 0;
    return _load();
  }

  Future<HomeFeed> _load() {
    final future = AppScope.of(context).api.homeFeed();
    final entry = (userId: _userId, future: future);
    _cache = entry;
    // 失败的结果不留，下次进首页重新拉。
    future.catchError((Object _) {
      if (identical(_cache, entry)) _cache = null;
      return const HomeFeed(songTitle: '', songs: []);
    });
    return future;
  }

  /// 换一批：重新拉并回到第一列。
  void _refresh() {
    _lastPage = 0;
    if (_pages?.hasClients ?? false) _pages!.jumpToPage(0);
    setState(() {
      _future = _load();
    });
  }

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  /// 视口占比变了（窗口缩放）就换一个 PageController，尽量停在原来那一列。
  PageController _controllerFor(double fraction) {
    final old = _pages;
    if (old != null && old.viewportFraction == fraction) return old;
    final page = old != null && old.hasClients ? (old.page ?? 0).round() : _lastPage;
    final next = PageController(viewportFraction: fraction, initialPage: page);
    // 旧的还挂在这一帧的 PageView 上，下一帧再释放。
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    return _pages = next;
  }

  void _turn(int delta, int visible, int columns) {
    final pages = _pages;
    if (pages == null || !pages.hasClients) return;
    final current = (pages.page ?? 0).round();
    final target = (current + delta * visible).clamp(0, (columns - visible).clamp(0, columns));
    pages.animateToPage(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _body(
    AsyncSnapshot<HomeFeed> snap,
    List<SongRcmd>? items,
    int columns,
    double fraction, {
    required bool miuix,
  }) {
    if (snap.hasError) {
      return Center(
        child: TextButton(onPressed: _refresh, child: const Text('推荐加载失败，点击重试')),
      );
    }
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) {
      return Center(
        child: Text('暂无推荐', style: TextStyle(color: context.colors.textSecondary)),
      );
    }
    final songs = [for (final i in items) i.song];
    final rowHeight = miuix ? _miuixRowHeight : _rowHeight;
    return PageView.builder(
      controller: _controllerFor(fraction),
      padEnds: false,
      onPageChanged: (p) => _lastPage = p,
      itemCount: columns,
      itemBuilder: (context, col) {
        final rows = [
          for (var i = col * _perColumn; i < items.length && i < (col + 1) * _perColumn; i++)
            _SongRcmdRow(item: items[i], songs: songs, index: i, height: rowHeight),
        ];
        if (miuix) {
          // Miuix：每一列 3 首歌收进一张超椭圆卡片，内部用细线分隔，不再浮在灰底上。
          return Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Align(
              alignment: Alignment.topCenter,
              child: MiuixGroupedCard(dividerIndent: 76, dividerEndIndent: 14, children: rows),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Column(children: rows),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final miuix = m != null;
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 600;
        // 手机：一列占 88%，露出下一列；宽屏：每列约 360 宽，至少 2 列。
        final visible = narrow ? 1 : (c.maxWidth / 360).floor().clamp(2, 5);
        final fraction = narrow ? 0.88 : 1 / visible;
        return FutureBuilder<HomeFeed>(
          future: _future,
          builder: (context, snap) {
            final items = snap.data?.songs;
            final radar = snap.data?.radar ?? const <Playlist>[];
            final columns = items == null ? 0 : (items.length / _perColumn).ceil();
            final actionColor = m?.smallTitle;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionTitle(
                  snap.data?.songTitle ?? '根据你喜爱的歌曲推荐',
                  // 官方标题可能很长（如「听过的某某的人也在听」），允许折成两行。
                  maxLines: 2,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '换一批',
                        visualDensity: miuix ? VisualDensity.compact : null,
                        iconSize: miuix ? 20 : null,
                        color: actionColor,
                        onPressed: _refresh,
                        icon: const AppIcon(Icons.refresh_rounded),
                      ),
                      if (!narrow && columns > visible) ...[
                        IconButton(
                          tooltip: '上一页',
                          visualDensity: miuix ? VisualDensity.compact : null,
                          iconSize: miuix ? 20 : null,
                          color: actionColor,
                          onPressed: () => _turn(-1, visible, columns),
                          icon: const AppIcon(Icons.chevron_left_rounded),
                        ),
                        IconButton(
                          tooltip: '下一页',
                          visualDensity: miuix ? VisualDensity.compact : null,
                          iconSize: miuix ? 20 : null,
                          color: actionColor,
                          onPressed: () => _turn(1, visible, columns),
                          icon: const AppIcon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(height: miuix ? 4 : 12),
                SizedBox(
                  height: miuix ? _miuixRowHeight * _perColumn + 2 : _rowHeight * _perColumn,
                  child: _body(snap, items, columns, fraction, miuix: miuix),
                ),
                if (radar.isNotEmpty) ...[
                  SizedBox(height: miuix ? 20 : 32),
                  _SectionTitle(snap.data!.radarTitle, maxLines: 2),
                  SizedBox(height: miuix ? 4 : 12),
                  _RadarPlaylists(playlists: radar, narrow: narrow),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// 雷达歌单：横向滚动的大封面卡片，左上角播放量，右下角播放键，下面两行标题。
class _RadarPlaylists extends StatelessWidget {
  const _RadarPlaylists({required this.playlists, required this.narrow});

  final List<Playlist> playlists;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final width = narrow ? 150.0 : 180.0;
    const titleHeight = 8 + 15 * 1.4 * 2 + 6;
    return SizedBox(
      height: width + titleHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: playlists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => SizedBox(
          width: width,
          child: _RadarCard(playlist: playlists[i]),
        ),
      ),
    );
  }
}

class _RadarCard extends StatelessWidget {
  const _RadarCard({required this.playlist});

  final Playlist playlist;

  Future<void> _play(BuildContext context) async {
    final api = AppScope.of(context).api;
    final player = PlayerScope.read(context);
    try {
      final detail = await api.playlistDetail(playlist.id);
      if (detail.tracks.isEmpty) return AppScope.toast('歌单是空的');
      await player.playQueue(detail.tracks, title: playlist.name, sourceId: playlist.id);
    } catch (e) {
      AppScope.toast('歌单加载失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = playlist;
    final miuix = context.miuix != null;
    final radius = miuix ? MiuixRadius.card : AppRadius.card;
    return PressScale(
      child: InkWell(
        customBorder: miuix ? miuixSquircle(radius) : null,
        borderRadius: miuix ? null : BorderRadius.circular(radius),
        onTap: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => PlaylistPage(playlist: p))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverArt(
                  palette: p.palette,
                  seed: p.id,
                  imageUrl: p.coverUrl,
                  radius: radius,
                ),
                if (miuix) ...[
                  Positioned(
                    left: 8,
                    top: 8,
                    child: DecoratedBox(
                      decoration: const ShapeDecoration(
                        color: Color(0x6B000000),
                        shape: StadiumBorder(),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 2, 7, 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const AppIcon(Icons.headphones_rounded, size: 12, color: Colors.white),
                            const SizedBox(width: 3),
                            Text(
                              formatPlayCount(p.playCount),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: IconButton(
                      tooltip: '播放',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0x73000000),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: () => _play(context),
                      icon: const AppIcon(Icons.play_arrow_rounded, size: 22),
                    ),
                  ),
                ] else ...[
                  // 上下各垫一层渐变，保证白字可读。
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.all(Radius.circular(AppRadius.card)),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x55000000),
                            Color(0x00000000),
                            Color(0x00000000),
                            Color(0x44000000),
                          ],
                          stops: [0, 0.3, 0.7, 1],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 6,
                    child: Row(
                      children: [
                        const AppIcon(Icons.headphones_rounded, size: 14, color: Colors.white),
                        const SizedBox(width: 3),
                        Text(
                          formatPlayCount(p.playCount),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: IconButton(
                      tooltip: '播放',
                      onPressed: () => _play(context),
                      icon: const AppIcon(Icons.play_arrow_rounded, size: 30, color: Colors.white),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              p.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: miuix ? 13.5 : 15,
                fontWeight: miuix ? FontWeight.w500 : FontWeight.w400,
                height: 1.38,
                color: context.colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 推荐的一行：封面、歌名、（喜欢 / 推荐理由或音质）+ 歌手、播放按钮。
/// 点了从这首开始放整组推荐，长按打开歌曲菜单。
class _SongRcmdRow extends StatelessWidget {
  const _SongRcmdRow({
    required this.item,
    required this.songs,
    required this.index,
    required this.height,
  });

  final SongRcmd item;
  final List<Song> songs;
  final int index;
  final double height;

  @override
  Widget build(BuildContext context) {
    final song = item.song;
    final m = context.miuix;
    final miuix = m != null;
    final scheme = context.scheme;
    final player = PlayerScope.of(context);
    final playing = player.current?.id == song.id;
    final liked = AccountScope.of(context).isLiked(song.id);
    void play() => PlayerScope.read(context).playQueue(songs, start: index, title: '为你推荐');
    // 正在放的这首：按钮变成暂停 / 继续，不从头再放。
    final sounding = playing && player.isPlaying;
    // 推荐理由优先，没有时显示音质角标，和官方一样两者只显示一个。
    final badge = item.tag ?? item.quality;
    final rowContent = Row(
      children: [
        SizedBox(
          width: miuix ? 52 : 60,
          child: CoverArt(
            palette: song.palette,
            seed: song.id,
            imageUrl: song.coverUrl,
            radius: miuix ? 10 : AppRadius.card,
          ),
        ),
        SizedBox(width: miuix ? 12 : 14),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: miuix ? 15.5 : 16,
                  fontWeight: playing ? FontWeight.w600 : FontWeight.w500,
                  color: playing ? context.colors.accent : context.colors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (liked) ...[
                    AppIcon(Icons.favorite_rounded, size: 14, color: context.colors.negative),
                    const SizedBox(width: 4),
                  ],
                  if (badge != null) ...[
                    Flexible(flex: 0, child: _RcmdBadge(badge, filled: item.tag != null)),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: m?.summary ?? context.colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (miuix)
          IconButton(
            tooltip: sounding ? '暂停' : (playing ? '继续播放' : '播放'),
            style: IconButton.styleFrom(
              backgroundColor: playing ? scheme.primaryContainer : scheme.surfaceContainerHigh,
              foregroundColor: playing ? scheme.primary : scheme.onSurfaceVariant,
              minimumSize: const Size(34, 34),
              padding: EdgeInsets.zero,
            ),
            onPressed: playing ? () => PlayerScope.read(context).toggle() : play,
            icon: AppIcon(sounding ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20),
          )
        else
          IconButton(
            tooltip: sounding ? '暂停' : (playing ? '继续播放' : '播放'),
            visualDensity: VisualDensity.compact,
            onPressed: playing ? () => PlayerScope.read(context).toggle() : play,
            icon: AppIcon(
              sounding ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: playing ? context.colors.accent : context.colors.textSecondary,
            ),
          ),
      ],
    );
    return SizedBox(
      height: height,
      child: InkWell(
        borderRadius: miuix ? null : BorderRadius.circular(AppRadius.card),
        onTap: play,
        onLongPress: () => showSongActions(context, song),
        child: miuix
            ? Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: rowContent)
            : rowContent,
      ),
    );
  }
}

/// 小标签：推荐理由（tertiary 容器色）或音质（primary 描边）。
class _RcmdBadge extends StatelessWidget {
  const _RcmdBadge(this.text, {required this.filled});

  final String text;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final miuix = context.miuix != null;
    final scheme = context.scheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 140),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: miuix ? 5 : 4, vertical: 1),
        decoration: miuix
            ? ShapeDecoration(
                color: filled ? scheme.primaryContainer : null,
                shape: miuixSquircle(
                  6,
                  side: filled
                      ? BorderSide.none
                      : BorderSide(color: scheme.primary.withValues(alpha: 0.65), width: 0.8),
                ),
              )
            : BoxDecoration(
                color: filled ? scheme.tertiaryContainer : null,
                border: Border.all(
                  color: filled ? Colors.transparent : scheme.primary.withValues(alpha: 0.7),
                ),
                borderRadius: BorderRadius.circular(AppRadius.tag),
              ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: filled ? scheme.onTertiaryContainer : scheme.primary,
            height: 1.3,
          ),
        ),
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting();

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final text = Theme.of(context).textTheme;
    final heading = switch (AccountScope.of(context).profile) {
      final p? => '${greetingFor(DateTime.now())}，${p.nickname}',
      null => greetingFor(DateTime.now()),
    };
    if (m != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: context.scheme.onSurface,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 2),
            Text('由此开启好心情 ~', style: TextStyle(fontSize: 13, color: m.summary)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: text.titleLarge?.copyWith(color: context.scheme.onSurface)),
        const SizedBox(height: 4),
        Text('由此开启好心情 ~', style: text.bodyLarge?.copyWith(color: context.scheme.onSurfaceVariant)),
      ],
    );
  }
}

/// 分区标题：Material 3 用 titleLarge，Miuix 用 SmallTitle（14sp 粗体灰蓝字，左侧和卡片内容对齐）。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing, this.maxLines = 1});

  final String title;
  final int maxLines;

  /// 标题右侧的按钮（如「换一批」）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    if (context.miuix != null) {
      return MiuixSmallTitle(
        title,
        trailing: trailing,
        maxLines: maxLines,
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(color: context.scheme.onSurface),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// 填充卡片：Material 3 为 surfaceContainerHighest 圆角卡；Miuix 为 16dp 超椭圆卡片。
class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.onTap,
    this.color,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (context.miuix != null) {
      return MiuixCard(
        color: color,
        padding: padding,
        onTap: onTap,
        pressScale: true,
        child: child,
      );
    }
    return PressScale(
      child: Card(
        color: color ?? context.scheme.surfaceContainerHighest,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _ShortcutCard extends StatelessWidget {
  const _ShortcutCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.palette,
    required this.seed,
    required this.onTap,
    this.imageUrl,
    this.fallbackImage,
    this.grouped = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> palette;
  final String seed;
  final VoidCallback onTap;

  /// 卡片封面；为 null 时用 [palette] 生成的占位图。
  final String? imageUrl;
  final Future<String?> Function()? fallbackImage;

  /// Miuix 下嵌在 [MiuixGroupedCard] 里，自己不再套外层卡片。
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final m = context.miuix;
    final text = Theme.of(context).textTheme;
    if (grouped && m != null) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                child: CoverArt(
                  palette: palette,
                  seed: seed,
                  imageUrl: imageUrl,
                  fallbackImage: fallbackImage,
                  radius: 12,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AppIcon(icon, size: 17, color: scheme.primary),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: m.summary),
                    ),
                  ],
                ),
              ),
              AppIcon(Icons.chevron_right_rounded, size: 20, color: m.summary.withValues(alpha: 0.7)),
            ],
          ),
        ),
      );
    }
    return _Panel(
      onTap: onTap,
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: CoverArt(
              palette: palette,
              seed: seed,
              imageUrl: imageUrl,
              fallbackImage: fallbackImage,
              radius: AppRadius.card,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AppIcon(icon, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Text(title, style: text.titleMedium?.copyWith(color: scheme.onSurface)),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          AppIcon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// 每日推荐卡片：登录后用今天推荐的第一首歌的封面。
class _DailyCard extends StatefulWidget {
  const _DailyCard({super.key, this.grouped = false});

  final bool grouped;

  @override
  State<_DailyCard> createState() => _DailyCardState();
}

class _DailyCardState extends State<_DailyCard> {
  Song? _first;

  @override
  void initState() {
    super.initState();
    if (AccountScope.read(context).isLoggedIn) _load();
  }

  Future<void> _load() async {
    try {
      final songs = await AppScope.of(context).api.dailySongs();
      if (mounted && songs.isNotEmpty) setState(() => _first = songs.first);
    } catch (_) {
      // 取不到就保留占位封面。
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = AccountScope.of(context).isLoggedIn;
    final first = _first;
    return _ShortcutCard(
      title: '每日推荐',
      subtitle: !loggedIn
          ? '登录后查看'
          : first == null
          ? '根据你的音乐口味 · 每日更新'
          : '${first.title} - ${first.artist}',
      icon: Icons.calendar_today_rounded,
      palette: _dailyPalette,
      seed: 'daily',
      imageUrl: first?.coverUrl,
      grouped: widget.grouped,
      onTap: () => loggedIn ? DailySongsPage.open(context) : LoginPage.open(context),
    );
  }
}

const _fmIcons = {
  FmMode.normal: Icons.radio_rounded,
  FmMode.familiar: Icons.favorite_rounded,
  FmMode.explore: Icons.explore_rounded,
  FmMode.aiDj: Icons.auto_awesome_rounded,
  FmMode.exercise: Icons.directions_run_rounded,
  FmMode.focus: Icons.center_focus_strong_rounded,
  FmMode.night: Icons.nightlight_round,
};

class _PersonalFmCard extends StatelessWidget {
  const _PersonalFmCard();

  Future<void> _start(BuildContext context) async {
    if (!AccountScope.read(context).isLoggedIn) return LoginPage.open(context);
    final services = AppScope.of(context);
    final mode = services.settings.fmMode;
    try {
      await PlayerScope.read(context)
          .playRadio(() => services.api.personalFm(mode: mode), title: _title(mode));
    } catch (e) {
      AppScope.toast('私人 FM 加载失败：$e');
    }
  }

  static String _title(FmMode mode) => mode == FmMode.normal ? '私人 FM' : '私人 FM · ${mode.label}';

  /// 选模式：存下来；正在放私人 FM 时按新模式重新开始。
  Future<void> _pickMode(BuildContext context) async {
    final settings = AppScope.of(context).settings;
    final picked = await showAppBottomSheet<FmMode>(
      context: context,
      showDragHandle: true,
      // 默认最高只到屏幕的 9/16，选项多时下面的看不到；放开后按内容撑高，最多到状态栏下面。
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '私人 FM 模式',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              for (final m in FmMode.values)
                ListTile(
                  leading: AppIcon(_fmIcons[m]),
                  title: Text(m.label),
                  subtitle: Text(m.description),
                  trailing: m == settings.fmMode
                      ? AppIcon(Icons.check_rounded, color: context.colors.accent)
                      : null,
                  onTap: () => Navigator.of(context).pop(m),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !context.mounted || picked == settings.fmMode) return;
    settings.fmMode = picked;
    if (PlayerScope.read(context).isRadio) await _start(context);
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final scheme = context.scheme;
    final miuix = context.miuix != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = Theme.of(context).textTheme;
    // 正在放私人 FM：封面换成当前这首，点击打开播放页而不是重新开始。
    final playing = player.isRadio ? player.current : null;
    final open = playing != null ? () => openNowPlaying(context) : () => _start(context);
    return _Panel(
      color: scheme.primaryContainer,
      padding: EdgeInsets.all(miuix ? 14 : 16),
      onTap: open,
      child: Row(
        children: [
          SizedBox(
            width: miuix ? 80 : 88,
            child: CoverArt(
              palette: playing?.palette ?? _fmPalette,
              seed: playing?.id ?? 'fm',
              imageUrl: playing?.coverUrl,
              radius: miuix ? 14 : AppRadius.card,
              icon: playing == null ? Icons.radio_rounded : null,
            ),
          ),
          SizedBox(width: miuix ? 14 : 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '私人 FM',
                  style: miuix
                      ? TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: scheme.onPrimaryContainer,
                        )
                      : text.titleLarge?.copyWith(color: scheme.onPrimaryContainer),
                ),
                SizedBox(height: miuix ? 4 : 2),
                ListenableBuilder(
                  listenable: AppScope.of(context).settings,
                  builder: (context, _) {
                    final mode = AppScope.of(context).settings.fmMode;
                    final pillContent = Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(_fmIcons[mode], size: 15, color: scheme.onPrimaryContainer),
                        const SizedBox(width: 4),
                        Text(
                          '${mode.label}模式',
                          style: (miuix
                                  ? const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)
                                  : text.labelLarge)
                              ?.copyWith(color: scheme.onPrimaryContainer),
                        ),
                        AppIcon(
                          Icons.arrow_drop_down_rounded,
                          size: 18,
                          color: scheme.onPrimaryContainer,
                        ),
                      ],
                    );
                    if (miuix) {
                      return Material(
                        color: scheme.primary.withValues(alpha: dark ? 0.24 : 0.12),
                        shape: const StadiumBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _pickMode(context),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
                            child: pillContent,
                          ),
                        ),
                      );
                    }
                    return InkWell(
                      onTap: () => _pickMode(context),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: pillContent,
                      ),
                    );
                  },
                ),
                SizedBox(height: miuix ? 4 : 2),
                Text(
                  playing == null ? '根据你的口味连续播放' : '正在播放：${playing.title} - ${playing.artist}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (miuix ? const TextStyle(fontSize: 13) : text.bodyMedium)?.copyWith(
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (miuix)
            IconButton.filled(
              tooltip: playing != null ? '打开播放页' : '开始播放',
              style: IconButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                shape: miuixSquircle(14),
                minimumSize: const Size(44, 44),
              ),
              onPressed: open,
              icon: AppIcon(playing != null ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded),
            )
          else
            IconButton.filled(
              tooltip: playing != null ? '打开播放页' : '开始播放',
              onPressed: open,
              icon: AppIcon(playing != null ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded),
            ),
        ],
      ),
    );
  }
}
