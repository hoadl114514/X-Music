import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../state/room_feed.dart';
import 'room_chat.dart';

class RoomPanel extends StatefulWidget {
  const RoomPanel({required this.feed, super.key});
  final RoomFeed feed;
  @override
  State<RoomPanel> createState() => _RoomPanelState();
}

class _RoomPanelState extends State<RoomPanel> {
  final _query = TextEditingController();
  int get _tab => widget.feed.tab;
  set _tab(int value) => widget.feed.tab = value;
  bool _working = false;
  List<Song> _results = const [];
  bool _searched = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await action();
    } catch (e) {
      if (mounted) AppScope.toast('$e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _search() => _run(() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    final result = await widget.feed.api.searchSongs(query);
    if (!mounted || query != _query.text.trim()) return;
    _results = result.songs;
    _searched = true;
  });

  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final played = _tab == 2;
        final songs = feed.tracks[played]!;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  for (final (i, label) in ['聊天', '待播', '已播', feed.follow ? '荐歌' : '点歌'].indexed)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            backgroundColor: i == _tab
                                ? Theme.of(context).colorScheme.secondaryContainer
                                : null,
                            foregroundColor: i == _tab
                                ? Theme.of(context).colorScheme.onSecondaryContainer
                                : Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                          onPressed: () {
                            FocusScope.of(context).unfocus();
                            setState(() => _tab = i);
                            if (i == 1 || i == 2) unawaited(feed.refreshTracks(i == 2));
                            if (i == 0) unawaited(feed.refreshChat());
                          },
                          child: Text(
                            label,
                            style: TextStyle(
                              fontWeight: i == _tab ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_working) const LinearProgressIndicator(),
            if (_tab == 0)
              Expanded(child: RoomChat(feed: feed))
            else if (_tab == 3) ...[
              TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  hintText: '搜索歌曲或歌手',
                  suffixIcon: IconButton(
                    onPressed: _working ? null : _search,
                    tooltip: '搜索',
                    icon: const Icon(Icons.search),
                  ),
                ),
              ),
              if (_searched && _results.isEmpty) const Text('没找到相关歌曲'),
              if (_results.isNotEmpty)
                Expanded(
                  child: ListView.builder(
                    primary: false,
                    itemCount: _results.length,
                    itemBuilder: (context, i) {
                      final song = _results[i];
                      return ListTile(
                        title: Text(song.title),
                        subtitle: Text(song.artist),
                        trailing: IconButton(
                          tooltip: feed.follow ? '推荐给主理人' : '加入待播',
                          icon: const Icon(Icons.playlist_add_rounded),
                          onPressed: _working
                              ? null
                              : () => _run(() async {
                                  await feed.enqueue(song.id);
                                  if (!mounted) return;
                                  if (feed.follow) {
                                    AppScope.toast('已推荐给主理人');
                                  } else {
                                    setState(() => _tab = 1);
                                  }
                                }),
                        ),
                      );
                    },
                  ),
                ),
            ] else ...[
              if (feed.loading(played)) const LinearProgressIndicator(),
              if (feed.errors[played] case final error?)
                TextButton(onPressed: () => feed.refreshTracks(played), child: Text('$error，点击重试')),
              Expanded(
                child: songs.isEmpty
                    ? Center(child: Text(played ? '还没有播放记录' : '还没有人点歌'))
                    : ListView.builder(
                        key: ValueKey(played),
                        primary: false,
                        itemCount: songs.length + (feed.hasMore(played) ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i == songs.length) {
                            return TextButton(
                              onPressed: feed.loading(played)
                                  ? null
                                  : () => feed.refreshTracks(played, more: true),
                              child: const Text('加载更多'),
                            );
                          }
                          final song = songs[i];
                          return ListTile(
                            leading: Text('${i + 1}'),
                            title: Text(song.title),
                            subtitle: Text(
                              [
                                song.artist,
                                if (song.requester.isNotEmpty) '${song.requester} 点播',
                              ].where((v) => v.isNotEmpty).join(' · '),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ],
        );
      },
    );
  }
}
