import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app.dart';
import '../data/listen_room.dart';
import '../state/room_feed.dart';
import '../widgets/retry_image.dart';
import 'music/nav.dart';

class RoomChat extends StatefulWidget {
  const RoomChat({super.key, required this.feed});
  final RoomFeed feed;

  @override
  State<RoomChat> createState() => _RoomChatState();
}

class _RoomChatState extends State<RoomChat> {
  late final _input = TextEditingController(text: widget.feed.draft);
  final _scroll = ScrollController();
  bool _sending = false;
  late final Timer _poll;
  // 往上翻时冻结列表的最新端。较旧的分页可以继续追加，不会被新消息推走。
  String? _anchor;
  bool _canPage = true;
  RoomFeed get feed => widget.feed;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_moved);
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) unawaited(feed.pollChat());
    });
  }

  void _moved() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels < 20 && _anchor != null) {
      setState(() => _anchor = null);
    } else if (position.pixels > 64 && _anchor == null && feed.messages.isNotEmpty) {
      _anchor = feed.messages.last.id;
    }
    if (position.extentAfter > 160) _canPage = true;
    if (_canPage && position.extentAfter < 80 && feed.hasEarlier && !feed.loadingChat) {
      _canPage = false;
      unawaited(feed.refreshChat(earlier: true));
    }
  }

  void _latest() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _anchor = null);
  }

  Future<void> _send() async {
    final source = _input.text;
    if (_sending || source.trim().isEmpty || feed.chatId.isEmpty) return;
    setState(() => _sending = true);
    final room = feed;
    try {
      await room.send(source);
      if (room.draft == source) room.draft = '';
      if (!mounted) return;
      if (_input.text == source) _input.clear();
      _latest();
    } catch (e) {
      if (mounted) AppScope.toast('发送失败，已保留草稿。$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _poll.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final messages = feed.messages;
    final anchor = _anchor == null ? -1 : messages.lastIndexWhere((m) => m.id == _anchor);
    final count = anchor < 0 ? messages.length : anchor + 1;
    final unread = messages.length - count;
    final enabled = feed.chatId.isNotEmpty;
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (count == 0 && !feed.hasEarlier)
                Center(
                  child: feed.loadingChat
                      ? const CircularProgressIndicator()
                      : feed.chatError != null
                      ? TextButton.icon(
                          onPressed: feed.refreshChat,
                          icon: const Icon(Icons.refresh),
                          label: Text('${feed.chatError}，重试'),
                        )
                      : Text('还没有消息，聊聊正在听的歌吧', style: TextStyle(color: colors.onSurfaceVariant)),
                )
              else
                RefreshIndicator(
                  onRefresh: feed.refreshChat,
                  child: ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    physics: const AlwaysScrollableScrollPhysics(),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    itemCount: count + 1,
                    // 来新消息时按 id 找回原来的气泡，正在选的文字不会丢。
                    findChildIndexCallback: (key) {
                      final i = messages.indexWhere((m) => ValueKey(m.id) == key);
                      return i < 0 || i >= count ? null : count - i - 1;
                    },
                    itemBuilder: (context, index) {
                      if (index == count) {
                        return Center(
                          child: feed.hasEarlier
                              ? TextButton(
                                  onPressed: feed.loadingChat
                                      ? null
                                      : () => feed.refreshChat(earlier: true),
                                  child: Text(
                                    feed.olderError != null
                                        ? '加载失败，重试'
                                        : feed.loadingChat
                                        ? '加载中…'
                                        : '查看更早消息',
                                  ),
                                )
                              : Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Text(
                                    '已是最早消息',
                                    style: Theme.of(context).textTheme.labelSmall,
                                  ),
                                ),
                        );
                      }
                      final i = count - index - 1;
                      final message = messages[i];
                      final previous = i > 0 ? messages[i - 1] : null;
                      return _Bubble(
                        key: ValueKey(message.id),
                        message: message,
                        sender: feed.sender(message),
                        mine: message.uid == feed.me,
                        showTime: previous == null || message.time - previous.time >= 300000,
                      );
                    },
                  ),
                ),
              if (unread > 0 || (count > 0 && feed.chatError != null))
                Positioned(
                  bottom: 6,
                  right: 14,
                  child: FilledButton.tonalIcon(
                    onPressed: unread > 0 ? _latest : feed.refreshChat,
                    icon: Icon(unread > 0 ? Icons.arrow_downward_rounded : Icons.refresh, size: 17),
                    label: Text(unread > 0 ? '$unread 条新消息' : '接收失败，重试'),
                  ),
                ),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45))),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  enabled: enabled,
                  minLines: 1,
                  maxLines: MediaQuery.viewInsetsOf(context).bottom > 0 ? 2 : 4,
                  maxLength: 300,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  onChanged: (v) => feed.draft = v,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: enabled ? '聊聊这首歌…' : '等待聊天室连接',
                    filled: true,
                    fillColor: colors.surfaceContainerHighest,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder(
                valueListenable: _input,
                builder: (context, value, _) => IconButton.filled(
                  style: IconButton.styleFrom(minimumSize: const Size.square(46)),
                  onPressed: !enabled || _sending || value.text.trim().isEmpty ? null : _send,
                  tooltip: '发送',
                  icon: _sending
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.arrow_upward_rounded),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.sender,
    required this.mine,
    required this.showTime,
  });
  final RoomMessage message;
  final ({String name, String? avatar}) sender;
  final bool mine;
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final time = DateTime.fromMillisecondsSinceEpoch(message.time);
    final local = MaterialLocalizations.of(context);
    final today = DateUtils.isSameDay(time, DateTime.now());
    final name = sender.name;
    final fg = mine ? scheme.onPrimary : scheme.onSurface;
    final avatar = _Avatar(uid: message.uid, name: name, url: sender.avatar);
    return Column(
      children: [
        if (showTime && message.time > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              [
                if (!today) local.formatShortDate(time),
                local.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true),
              ].join('  '),
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mine) ...[avatar, const SizedBox(width: 9)],
              Flexible(
                child: Column(
                  crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                    if (!mine)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    Container(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.73,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: mine ? scheme.primary : scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(18).copyWith(
                          topLeft: Radius.circular(mine ? 18 : 4),
                          topRight: Radius.circular(mine ? 4 : 18),
                        ),
                      ),
                      // 长按（电脑上拖动）可以只选一部分文字，菜单里也能直接复制整条。
                      child: SelectableText(
                        message.text,
                        selectionColor: fg.withValues(alpha: 0.28),
                        contextMenuBuilder: (context, state) =>
                            AdaptiveTextSelectionToolbar.buttonItems(
                              anchors: state.contextMenuAnchors,
                              buttonItems: [
                                ...state.contextMenuButtonItems,
                                ContextMenuButtonItem(
                                  label: '复制整条',
                                  onPressed: () {
                                    state.hideToolbar();
                                    unawaited(Clipboard.setData(ClipboardData(text: message.text)));
                                    AppScope.toast('已复制消息');
                                  },
                                ),
                              ],
                            ),
                        style: theme.textTheme.bodyLarge?.copyWith(color: fg, height: 1.38),
                      ),
                    ),
                  ],
                ),
              ),
              if (mine) ...[const SizedBox(width: 9), avatar],
            ],
          ),
        ),
      ],
    );
  }
}

/// 消息旁的头像，点了打开这个人的主页。没有图时显示昵称首字。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.uid, required this.name, required this.url});
  final int uid;
  final String name;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    return Tooltip(
      message: '查看$name的主页',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: uid > 0 ? () => openUser(context, uid, name: name) : null,
        child: CircleAvatar(
          radius: 19,
          foregroundImage: url == null ? null : retryImage(url),
          onForegroundImageError: url == null ? null : (_, _) {},
          child: Text(name.characters.first, style: Theme.of(context).textTheme.labelMedium),
        ),
      ),
    );
  }
}
