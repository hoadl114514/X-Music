import 'package:flutter/material.dart';

import '../app/app.dart';
import '../data/format.dart';
import '../data/models.dart';
import '../shell/destinations.dart';
import '../shell/player_bar.dart';
import '../state/account_controller.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';

import '../widgets/app_dialog.dart';
import '../widgets/cover_art.dart';

import '../widgets/motion.dart';
import '../widgets/signal_mark.dart';
import '../widgets/playlist_card.dart';
import 'library/library_page.dart';
import 'library/playlist_page.dart';
import 'library/song_actions.dart';
import 'login_page.dart';
import 'music/daily_songs_page.dart';
import 'now_playing/now_playing_page.dart';

const _dailyPalette = [Color(0xFF171717), Color(0xFFB51B16), Color(0xFFFF6554)];
const _likedPalette = [Color(0xFF1ED760), Color(0xFF105937), Color(0xFF1F1A3A)];

/// 首页：每日推荐、我喜欢、私人 FM、根据你喜爱的歌曲推荐、推荐歌单。
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onNavigate});

  final ValueChanged<Destination> onNavigate;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;

    final hPad = width < 600 ? (16.0) : 24.0;
    final account = AccountScope.of(context);

    return Scrollbar(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, (12) + topBarsInset(context), hPad, 0),
            sliver: SliverList.list(
              children: [
                // 首屏逐块入场：问候语、快捷卡片、推荐依次从下方滑上来。
                const Entrance(index: 0, child: _Greeting()),
                const SizedBox(height: 24),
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
                      final dailyCard = _DailyCard(key: ValueKey(account.profile?.userId));
                      final shortcuts =
                          c.maxWidth < 350 || MediaQuery.textScalerOf(context).scale(14) > 17
                          ? Column(children: [dailyCard, const SizedBox(height: 8), likedCard])
                          : Row(
                              children: [
                                Expanded(child: dailyCard),
                                const SizedBox(width: 8),
                                Expanded(child: likedCard),
                              ],
                            );
                      if (c.maxWidth < 760) {
                        return Column(
                          children: [
                            shortcuts,
                            const SizedBox(height: 16),
                            const _PersonalFmCard(),
                          ],
                        );
                      }
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: shortcuts),
                            const SizedBox(width: 20),
                            const Expanded(child: _PersonalFmCard()),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 32),
                // 登录状态变了（换号、退出）就重新拉推荐。
                Entrance(index: 2, child: _SongRcmdSection(key: ValueKey(account.profile?.userId))),
              ],
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 32, hPad, 16),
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

  Widget _body(AsyncSnapshot<HomeFeed> snap, List<SongRcmd>? items, int columns, double fraction) {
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
    const rowHeight = _rowHeight;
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

        return Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Column(children: rows),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
            final actionColor = context.colors.textSecondary;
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
                        visualDensity: null,
                        iconSize: null,
                        color: actionColor,
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                      if (!narrow && columns > visible) ...[
                        IconButton(
                          tooltip: '上一页',
                          visualDensity: null,
                          iconSize: null,
                          color: actionColor,
                          onPressed: () => _turn(-1, visible, columns),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        IconButton(
                          tooltip: '下一页',
                          visualDensity: null,
                          iconSize: null,
                          color: actionColor,
                          onPressed: () => _turn(1, visible, columns),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: _rowHeight * _perColumn,
                  child: _body(snap, items, columns, fraction),
                ),
                if (radar.isNotEmpty) ...[
                  const SizedBox(height: 32),
                  _SectionTitle(snap.data!.radarTitle, maxLines: 2),
                  const SizedBox(height: 12),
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

    const radius = AppRadius.card;
    return PressScale(
      child: InkWell(
        customBorder: null,
        borderRadius: BorderRadius.circular(radius),
        onTap: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => PlaylistPage(playlist: p))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverArt(palette: p.palette, seed: p.id, imageUrl: p.coverUrl, radius: radius),
                ...[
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
                        const Icon(Icons.headphones_rounded, size: 14, color: Colors.white),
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
                      icon: const Icon(Icons.play_arrow_rounded, size: 30, color: Colors.white),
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
                fontSize: 15,
                fontWeight: FontWeight.w400,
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
          width: 60,
          child: CoverArt(
            palette: song.palette,
            seed: song.id,
            imageUrl: song.coverUrl,
            radius: AppRadius.card,
          ),
        ),
        const SizedBox(width: 14),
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
                  fontSize: 16,
                  fontWeight: playing ? FontWeight.w600 : FontWeight.w500,
                  color: playing ? context.colors.accent : context.colors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (liked) ...[
                    Icon(Icons.favorite_rounded, size: 14, color: context.colors.negative),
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
                      style: TextStyle(fontSize: 13, color: context.colors.textSecondary),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: sounding ? '暂停' : (playing ? '继续播放' : '播放'),
          visualDensity: VisualDensity.compact,
          onPressed: playing ? () => PlayerScope.read(context).toggle() : play,
          icon: Icon(
            sounding ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: playing ? context.colors.accent : context.colors.textSecondary,
          ),
        ),
      ],
    );
    return SizedBox(
      height: height,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: play,
        onLongPress: () => showSongActions(context, song),
        child: rowContent,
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
    final scheme = context.scheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 140),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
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
    final text = Theme.of(context).textTheme;
    final heading = switch (AccountScope.of(context).profile) {
      final p? => '${greetingFor(DateTime.now())}，${p.nickname}',
      null => greetingFor(DateTime.now()),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: text.titleLarge?.copyWith(color: context.scheme.onSurface)),
        const SizedBox(height: 4),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing, this.maxLines = 1});

  final String title;
  final int maxLines;

  /// 标题右侧的按钮（如「换一批」）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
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

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.card,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            SizedBox.square(
              dimension: 56,
              child: CoverArt(
                palette: palette,
                seed: seed,
                imageUrl: imageUrl,
                fallbackImage: fallbackImage,
                icon: icon,
                radius: 0,
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: context.colors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 每日推荐卡片：登录后用今天推荐的第一首歌的封面。
class _DailyCard extends StatefulWidget {
  const _DailyCard({super.key});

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
                  leading: Icon(_fmIcons[m]),
                  title: Text(m.label),
                  subtitle: Text(m.description),
                  trailing: m == settings.fmMode
                      ? Icon(Icons.check_rounded, color: context.colors.accent)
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

    final text = Theme.of(context).textTheme;
    // 正在放私人 FM：封面换成当前这首，点击打开播放页而不是重新开始。
    final playing = player.isRadio ? player.current : null;
    final open = playing != null ? () => openNowPlaying(context) : () => _start(context);
    return PressScale(
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadius.panel),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: MediaQuery.sizeOf(context).width < 360 ? 54 : 80,
                  child: playing == null
                      ? DecoratedBox(
                          decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                          child: const FractionallySizedBox(
                            widthFactor: 0.6,
                            heightFactor: 0.6,
                            child: SignalMark(),
                          ),
                        )
                      : CoverArt(
                          palette: playing.palette,
                          seed: playing.id,
                          imageUrl: playing.coverUrl,
                          radius: AppRadius.card,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('私人 FM', style: text.titleLarge?.copyWith(color: scheme.onSurface)),
                      const SizedBox(height: 2),
                      ListenableBuilder(
                        listenable: AppScope.of(context).settings,
                        builder: (context, _) {
                          final mode = AppScope.of(context).settings.fmMode;
                          final pillContent = Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_fmIcons[mode], size: 15, color: scheme.onSurface),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '${mode.label}模式',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.labelLarge?.copyWith(color: scheme.onSurface),
                                ),
                              ),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 18,
                                color: scheme.onSurface,
                              ),
                            ],
                          );

                          return InkWell(
                            onTap: () => _pickMode(context),
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: pillContent,
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 2),
                      Text(
                        playing == null
                            ? '根据你的口味连续播放'
                            : '正在播放：${playing.title} - ${playing.artist}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: (text.bodyMedium)?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.78),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: playing != null ? '打开播放页' : '开始播放',
                  onPressed: open,
                  icon: Icon(playing != null ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
