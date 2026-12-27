import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../state/room_feed.dart';

class RoomPanel extends StatefulWidget {
  const RoomPanel({required this.feed, super.key});
  final RoomFeed feed;
  @override
  State<RoomPanel> createState() => _RoomPanelState();
}

class _RoomPanelState extends State<RoomPanel> {
  final _input = TextEditingController();
  final _query = TextEditingController();
  int _tab = 0;
  bool _working = false;
  List<Song> _results = const [];
  bool _searched = false;

  @override
  void dispose() {
    _input.dispose();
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

  Future<void> _send() => _run(() async {
    final text = _input.text;
    await widget.feed.send(text);
    if (mounted && _input.text == text) _input.clear();
  });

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
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, label: Text('聊天')),
                ButtonSegment(value: 1, label: Text('待播')),
                ButtonSegment(value: 2, label: Text('已播')),
                ButtonSegment(value: 3, label: Text('点歌')),
              ],
              selected: {_tab},
              onSelectionChanged: (set) {
                setState(() => _tab = set.first);
                if (_tab == 1 || _tab == 2) unawaited(feed.refreshTracks(_tab == 2));
              },
            ),
            if (_working) const LinearProgressIndicator(),
            if (_tab == 0) ...[
              SizedBox(
                height: 230,
                child: feed.messages.isEmpty
                    ? Center(child: Text(feed.chatError ?? '和房间里的朋友聊聊吧'))
                    : ListView.builder(
                        reverse: true,
                        primary: false,
                        itemCount: feed.messages.length,
                        itemBuilder: (context, i) {
                          final message = feed.messages[feed.messages.length - 1 - i];
                          return ListTile(
                            dense: true,
                            title: Text(message.uid == feed.me ? '我' : message.name),
                            subtitle: Text(message.text),
                          );
                        },
                      ),
              ),
              TextField(
                controller: _input,
                maxLength: 300,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                enabled: feed.chatId.isNotEmpty,
                decoration: InputDecoration(
                  hintText: feed.chatId.isEmpty ? '等待聊天室连接' : '发送消息',
                  suffixIcon: IconButton(
                    onPressed: _working ? null : _send,
                    tooltip: '发送',
                    icon: const Icon(Icons.send_rounded),
                  ),
                ),
              ),
            ] else if (_tab == 3) ...[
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
                SizedBox(
                  height: 240,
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
              SizedBox(
                height: 240,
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
