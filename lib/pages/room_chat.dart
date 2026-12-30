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
  final _focus = FocusNode();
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
      // 上面盖着播放页、个人页等时不拉，回到这页再拉。
      if (_visible && (state == null || state == AppLifecycleState.resumed)) {
        unawaited(feed.pollChat());
      }
    });
  }

  bool _visible = true;

  /// 消息 id 到下标，找回气泡时不用每次从头查。每次 build 重建一次。
  Map<String, int> _ids = const {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        TickerMode.valuesOf(context).enabled && (ModalRoute.of(context)?.isCurrent ?? true);
    if (visible && !_visible) unawaited(feed.pollChat());
    _visible = visible;
    feed.chatOpen = visible;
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
    final reply = room.replyTo;
    try {
      await room.send(source, replyTo: reply);
      if (room.draft == source) room.draft = '';
      if (room.replyTo == reply) room.replyTo = null;
      if (!mounted) return;
      if (_input.text == source) _input.clear();
      _latest();
    } catch (e) {
      if (mounted) AppScope.toast('发送失败，已保留草稿。$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 光标前正在输入的 `@…`。
  static final _query = RegExp(r'@([^\s@]*)$');

  RegExpMatch? _mentionAt(TextEditingValue value) {
    final cursor = value.selection;
    if (!cursor.isValid || !cursor.isCollapsed) return null;
    return _query.firstMatch(value.text.substring(0, cursor.start));
  }

  /// 在光标处插入 `@昵称`。[from] 是已经输入的 @ 的位置，会一起替换掉。
  void _mention(String name, {int? from}) {
    final value = _input.value;
    final end = value.selection.isValid ? value.selection.end : value.text.length;
    final start = from ?? (value.selection.isValid ? value.selection.start : end);
    final text = value.text.replaceRange(start, end, '@$name ');
    if (text.characters.length > _limit) return AppScope.toast('字数不够了，先删掉一些再 @');
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + name.length + 2),
    );
    feed.draft = text;
    _focus.requestFocus();
  }

  void _reply(RoomMessage message) {
    setState(() => feed.replyTo = message);
    _focus.requestFocus();
  }

  /// 回复的开头也算在 300 字以内。
  int get _limit => switch (feed.replyTo) {
    null => 300,
    final reply => 300 - feed.replyPrefix(reply).characters.length,
  };

  @override
  void dispose() {
    _focus.dispose();
    _poll.cancel();
    feed.chatOpen = false;
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final messages = feed.messages;
    _ids = {for (final (i, m) in messages.indexed) m.id: i};
    final anchor = _anchor == null ? -1 : messages.lastIndexWhere((m) => m.id == _anchor);
    final count = anchor < 0 ? messages.length : anchor + 1;
    final unread = messages.length - count;
    final called = unread > 0 && messages.skip(count).any(feed.mentionsMe);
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
                      if (key is! ValueKey<String>) return null;
                      final i = _ids[key.value];
                      return i == null || i >= count ? null : count - i - 1;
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
                        calledMe: feed.mentionsMe(message),
                        onReply: () => _reply(message),
                        onMention: () => _mention(feed.sender(message).name),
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
                    label: Text(
                      called
                          ? '有人 @ 你 · $unread 条新消息'
                          : unread > 0
                          ? '$unread 条新消息'
                          : '接收失败，重试',
                    ),
                  ),
                ),
            ],
          ),
        ),
        ValueListenableBuilder(
          valueListenable: _input,
          builder: (context, value, _) {
            final match = _mentionAt(value);
            if (match == null || !enabled) return const SizedBox.shrink();
            final query = match[1]!.toLowerCase();
            final people = [
              for (final p in feed.mentionable)
                if (p.name.toLowerCase().contains(query)) p,
            ];
            if (people.isEmpty) return const SizedBox.shrink();
            return _MentionList(
              people: people,
              onPick: (name) => _mention(name, from: match.start),
            );
          },
        ),
        if (feed.replyTo case final reply?)
          _ReplyBar(
            name: feed.sender(reply).name,
            text: reply.body,
            onCancel: () => setState(() => feed.replyTo = null),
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
                  focusNode: _focus,
                  enabled: enabled,
                  minLines: 1,
                  maxLines: MediaQuery.viewInsetsOf(context).bottom > 0 ? 2 : 4,
                  maxLength: _limit,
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
    required this.calledMe,
    required this.onReply,
    required this.onMention,
  });
  final RoomMessage message;
  final ({String name, String? avatar}) sender;
  final bool mine;
  final bool showTime;

  /// 这条消息 @ 或回复了我。
  final bool calledMe;
  final VoidCallback onReply;
  final VoidCallback onMention;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final time = DateTime.fromMillisecondsSinceEpoch(message.time);
    final local = MaterialLocalizations.of(context);
    final today = DateUtils.isSameDay(time, DateTime.now());
    final name = sender.name;
    final fg = mine
        ? scheme.onPrimary
        : calledMe
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    final avatar = _Avatar(
      uid: message.uid,
      name: name,
      url: sender.avatar,
      onLongPress: mine ? null : onMention,
    );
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
                        color: mine
                            ? scheme.primary
                            : calledMe
                            ? scheme.secondaryContainer
                            : scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(18).copyWith(
                          topLeft: Radius.circular(mine ? 18 : 4),
                          topRight: Radius.circular(mine ? 4 : 18),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (message.quote case final quote?)
                            Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.only(left: 8),
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(color: fg.withValues(alpha: 0.45), width: 2.5),
                                ),
                              ),
                              child: Text(
                                '${quote.name}：${quote.text}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: fg.withValues(alpha: 0.75),
                                ),
                              ),
                            ),
                          // 长按（电脑上拖动）可以只选一部分文字，菜单里也能回复和复制整条。
                          // 用 SelectionArea 包普通文字：SelectableText 每条都带一整套输入框，
                          // 长列表里太重。
                          SelectionArea(
                            contextMenuBuilder: (context, state) =>
                                AdaptiveTextSelectionToolbar.buttonItems(
                                  anchors: state.contextMenuAnchors,
                                  buttonItems: [
                                    ...state.contextMenuButtonItems,
                                    ContextMenuButtonItem(
                                      label: '回复',
                                      onPressed: () {
                                        state.hideToolbar();
                                        onReply();
                                      },
                                    ),
                                    ContextMenuButtonItem(
                                      label: '复制整条',
                                      onPressed: () {
                                        state.hideToolbar();
                                        unawaited(
                                          Clipboard.setData(ClipboardData(text: message.body)),
                                        );
                                        AppScope.toast('已复制消息');
                                      },
                                    ),
                                  ],
                                ),
                            child: DefaultSelectionStyle(
                              selectionColor: fg.withValues(alpha: 0.28),
                              child: Text.rich(
                                _withMentions(message.body),
                                style: theme.textTheme.bodyLarge?.copyWith(color: fg, height: 1.38),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!mine)
                IconButton(
                  tooltip: '回复$name',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                  onPressed: onReply,
                  icon: const Icon(Icons.reply_rounded),
                ),
              if (mine) ...[const SizedBox(width: 9), avatar],
            ],
          ),
        ),
      ],
    );
  }
}

/// 消息旁的头像，点了打开这个人的主页，长按 @ 这个人。没有图时显示昵称首字。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.uid, required this.name, required this.url, this.onLongPress});
  final VoidCallback? onLongPress;
  final int uid;
  final String name;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    return Tooltip(
      message: '查看$name的主页',
      // 长按用来 @ 这个人，提示只在鼠标悬停时出现。
      triggerMode: TooltipTriggerMode.manual,
      child: InkWell(
        onLongPress: onLongPress,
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

/// 把 `@昵称` 加粗。昵称可以带空格，这里只认到第一个空白为止。
TextSpan _withMentions(String text) {
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in RegExp(r'@[^\s@「」]{1,40}').allMatches(text)) {
    spans
      ..add(TextSpan(text: text.substring(end, match.start)))
      ..add(
        TextSpan(
          text: match[0],
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    end = match.end;
  }
  return TextSpan(
    children: [
      ...spans,
      TextSpan(text: text.substring(end)),
    ],
  );
}

/// 输入 @ 后出现的选人列表。
class _MentionList extends StatelessWidget {
  const _MentionList({required this.people, required this.onPick});
  final List<({int uid, String name, String? avatar})> people;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 168),
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemExtent: 46,
          itemCount: people.length,
          itemBuilder: (context, i) {
            final (:uid, :name, :avatar) = people[i];
            return InkWell(
              key: ValueKey(uid),
              // 点选时不抢输入框的焦点，键盘不会收起。
              canRequestFocus: false,
              onTap: () => onPick(name),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 15,
                      foregroundImage: avatar == null ? null : retryImage(avatar),
                      onForegroundImageError: avatar == null ? null : (_, _) {},
                      child: Text(
                        name.isEmpty ? '?' : name.characters.first,
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 输入栏上方：正在回复谁的哪句话。
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.name, required this.text, required this.onCancel});
  final String name;
  final String text;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainer,
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Icon(Icons.reply_rounded, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '回复 $name：$text',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          IconButton(
            tooltip: '取消回复',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: onCancel,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
