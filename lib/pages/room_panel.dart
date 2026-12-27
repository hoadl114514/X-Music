import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../data/listen_room.dart';
import '../data/models.dart';
import '../state/room_feed.dart';
import '../theme/app_theme.dart';
import '../widgets/cover_art.dart';
import 'room_chat.dart';

/// 多人房和主理人房的下半部分：聊天、待播、已播和点歌四个分页。
class RoomPanel extends StatefulWidget {
  const RoomPanel({required this.feed, super.key});
  final RoomFeed feed;
  @override
  State<RoomPanel> createState() => _RoomPanelState();
}

class _RoomPanelState extends State<RoomPanel> {
  RoomFeed get feed => widget.feed;

  void _select(int i) {
    FocusScope.of(context).unfocus();
    setState(() => feed.tab = i);
    if (i == 1 || i == 2) unawaited(feed.refreshTracks(i == 2));
    if (i == 0) unawaited(feed.refreshChat());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final waiting = feed.tracks[false]!.length;
        final tabs = [
          (Icons.forum_outlined, Icons.forum_rounded, '聊天'),
          (
            Icons.queue_music_outlined,
            Icons.queue_music_rounded,
            waiting > 0 ? '待播 $waiting' : '待播',
          ),
          (Icons.history_rounded, Icons.history_rounded, '已播'),
          (
            Icons.add_circle_outline_rounded,
            Icons.add_circle_rounded,
            feed.follow && !feed.hosting ? '荐歌' : '点歌',
          ),
        ];
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: Container(
                height: 44,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  children: [
                    for (final (i, (icon, selectedIcon, label)) in tabs.indexed)
                      Expanded(
                        child: _Segment(
                          icon: i == feed.tab ? selectedIcon : icon,
                          label: label,
                          selected: i == feed.tab,
                          onTap: () => _select(i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Durations.short4,
                child: KeyedSubtree(
                  key: ValueKey(feed.tab),
                  child: switch (feed.tab) {
                    0 => RoomChat(feed: feed),
                    3 => _Request(feed: feed, onQueued: () => _select(1)),
                    _ => _Tracks(feed: feed, played: feed.tab == 2, onRequest: () => _select(3)),
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: Durations.short4,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected
              ? (Theme.of(context).brightness == Brightness.dark
                    ? scheme.surfaceContainerHighest
                    : scheme.surfaceContainerLowest)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 17, color: fg),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        color: fg,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 空列表、出错时居中显示的图标和说明。
class RoomEmpty extends StatelessWidget {
  const RoomEmpty({super.key, required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, shape: BoxShape.circle),
              child: Icon(icon, size: 30, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

class _Tracks extends StatelessWidget {
  const _Tracks({required this.feed, required this.played, required this.onRequest});

  final RoomFeed feed;
  final bool played;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final songs = feed.tracks[played]!;
    final loading = feed.loading(played);
    final error = feed.errors[played];
    if (songs.isEmpty) {
      if (loading) return const Center(child: CircularProgressIndicator());
      if (error != null) {
        return RoomEmpty(
          icon: Icons.cloud_off_rounded,
          text: error,
          action: FilledButton.tonal(
            onPressed: () => feed.refreshTracks(played),
            child: const Text('重试'),
          ),
        );
      }
      return RoomEmpty(
        icon: played ? Icons.history_rounded : Icons.queue_music_rounded,
        text: played
            ? (feed.follow ? '本次进房后放过的歌会出现在这里' : '还没有播放记录')
            : (feed.hosting
                  ? '待播是空的，去加几首歌吧'
                  : feed.follow
                  ? '主理人还没有排歌'
                  : '还没有人点歌，来点第一首吧'),
        action: played
            ? null
            : FilledButton.tonalIcon(
                onPressed: onRequest,
                icon: const Icon(Icons.add_rounded),
                label: Text(feed.follow && !feed.hosting ? '给主理人荐歌' : '去点歌'),
              ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => feed.refreshTracks(played, force: true),
      child: ListView.builder(
        key: PageStorageKey(played),
        primary: false,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        itemCount: songs.length + (feed.hasMore(played) ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == songs.length) {
            return Padding(
              padding: const EdgeInsets.all(8),
              child: Center(
                child: loading
                    ? const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : TextButton(
                        onPressed: () => feed.refreshTracks(played, more: true),
                        child: const Text('加载更多'),
                      ),
              ),
            );
          }
          return _TrackTile(track: songs[i], index: i + 1);
        },
      ),
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({required this.track, required this.index});

  final RoomTrack track;
  final int index;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '$index',
              textAlign: TextAlign.center,
              style: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox.square(
            dimension: 44,
            child: CoverArt(
              palette: [scheme.secondaryContainer, scheme.tertiaryContainer],
              seed: track.id,
              imageUrl: track.cover,
              radius: AppRadius.small,
              icon: Icons.music_note_rounded,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  track.artist.isEmpty ? '未知歌手' : track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (track.requester.isNotEmpty) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${track.requester} 点',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 点歌 / 荐歌：搜索后加入待播（主理人房是推荐给主理人）。
class _Request extends StatefulWidget {
  const _Request({required this.feed, required this.onQueued});

  final RoomFeed feed;
  final VoidCallback onQueued;

  @override
  State<_Request> createState() => _RequestState();
}

class _RequestState extends State<_Request> {
  final _query = TextEditingController();
  List<Song> _results = const [];
  Timer? _debounce;

  /// 正在输入，显示联想；提交搜索后显示结果。
  bool _typing = false;
  List<String> _words = const [];
  List<Song> _quick = const [];

  /// 只认最新一次输入或搜索的结果。
  int _generation = 0;
  bool _searching = false;
  bool _searched = false;
  String? _error;
  final _sending = <String>{};
  final _sent = <String>{};

  RoomFeed get feed => widget.feed;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _clear() {
    _debounce?.cancel();
    _generation++;
    setState(() {
      _query.clear();
      _typing = _searching = _searched = false;
      _words = const [];
      _quick = _results = const [];
      _error = null;
    });
  }

  void _onChanged(String value) {
    final text = value.trim();
    if (text.isEmpty) return _clear();
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _typing = true;
      _searching = false;
    });
    _debounce = Timer(const Duration(milliseconds: 250), () => _suggest(text, generation));
  }

  Future<void> _suggest(String text, int generation) async {
    // 两个接口互不影响，先到的先显示，失败的当作没有联想。
    Future<void> load<T>(Future<List<T>> request, void Function(List<T>) apply) async {
      final items = await request.catchError((Object _) => <T>[]);
      if (mounted && generation == _generation) setState(() => apply(items));
    }

    await Future.wait([
      load(feed.api.searchKeywords(text), (words) => _words = words),
      load(feed.api.searchSuggest(text).then((quick) => quick.songs), (songs) => _quick = songs),
    ]);
  }

  Future<void> _search([String? word]) async {
    if (word != null) _query.text = word;
    final query = _query.text.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _typing = false;
      _searching = true;
      _results = const [];
      _error = null;
    });
    try {
      final result = await feed.api.searchSongs(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = result.songs;
        _searched = true;
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = '搜索失败：$e');
    } finally {
      if (mounted && generation == _generation) setState(() => _searching = false);
    }
  }

  Future<void> _queue(Song song) async {
    if (!_sending.add(song.id)) return;
    setState(() {});
    try {
      final add = feed.hostAdd;
      await (add == null ? feed.enqueue(song.id) : add(song));
      if (!mounted) return;
      _sent.add(song.id);
      AppScope.toast(
        feed.follow && !feed.hosting ? '已推荐给主理人：${song.title}' : '已加入待播：${song.title}',
      );
      if (!feed.follow || feed.hosting) widget.onQueued();
    } catch (e) {
      if (mounted) AppScope.toast('$e');
    } finally {
      _sending.remove(song.id);
      if (mounted) setState(() {});
    }
  }

  Widget _songRow(Song song) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final sending = _sending.contains(song.id);
    final sent = _sent.contains(song.id);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 44,
            child: CoverArt(
              palette: song.palette,
              seed: song.id,
              imageUrl: song.coverUrl,
              radius: AppRadius.small,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  [song.artist, if (song.album.isNotEmpty) song.album].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          sent
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(Icons.check_circle_rounded, color: scheme.primary),
                )
              : FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: sending ? null : () => _queue(song),
                  child: sending
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(feed.follow && !feed.hosting ? '推荐' : '点歌'),
                ),
        ],
      ),
    );
  }

  /// 联想：输入本身、补全词，下面是几首可以直接推荐的歌。
  Widget _suggestions() {
    final scheme = context.scheme;
    final input = _query.text.trim();
    return ListView(
      primary: false,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      children: [
        for (final word in {input, ..._words}.take(6))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            leading: Icon(Icons.search_rounded, size: 20, color: scheme.onSurfaceVariant),
            title: Text(word, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => _search(word),
          ),
        if (_quick.isNotEmpty) const Divider(),
        for (final song in _quick.take(5)) _songRow(song),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final Widget body;
    if (_typing) {
      body = _suggestions();
    } else if (_searching) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error case final error?) {
      body = RoomEmpty(
        icon: Icons.cloud_off_rounded,
        text: error,
        action: FilledButton.tonal(onPressed: _search, child: const Text('重试')),
      );
    } else if (!_searched) {
      body = RoomEmpty(
        icon: Icons.search_rounded,
        text: feed.hosting
            ? '搜一首歌，放在当前这首后面'
            : feed.follow
            ? '搜一首歌推荐给主理人，主理人决定是否播放'
            : '搜一首歌加入待播，大家按顺序一起听',
      );
    } else if (_results.isEmpty) {
      body = const RoomEmpty(icon: Icons.music_off_rounded, text: '没找到相关歌曲，换个关键词试试');
    } else {
      body = ListView.builder(
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        itemCount: _results.length,
        itemBuilder: (context, i) => _songRow(_results[i]),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            onChanged: _onChanged,
            decoration: InputDecoration(
              hintText: '搜索歌曲、歌手',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除',
                      onPressed: _clear,
                      icon: const Icon(Icons.close_rounded),
                    ),
              filled: true,
              fillColor: scheme.surfaceContainerHigh,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(child: body),
      ],
    );
  }
}
