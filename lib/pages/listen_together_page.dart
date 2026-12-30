import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/netease_api.dart';
import '../app/app.dart';
import '../audio/system_media.dart';
import '../data/models.dart';
import '../state/account_controller.dart';
import '../state/listen_together.dart';
import '../state/player_controller.dart';
import '../state/room_feed.dart';
import '../state/settings.dart';
import '../theme/app_theme.dart';

import '../widgets/cover_art.dart';
import '../widgets/retry_image.dart';
import '../widgets/share.dart';
import 'login_page.dart';
import 'music/nav.dart';
import 'now_playing/now_playing_page.dart';
import 'room_panel.dart';

/// 一起听：开房间、用邀请链接加入；在房间里时显示成员、邀请链接和正在放的歌。
class ListenTogetherPage extends StatelessWidget {
  const ListenTogetherPage({super.key});

  static Future<void> open(BuildContext context) async {
    final services = AppScope.of(context);
    services.roomPages++;
    try {
      await SubPage.push(context, const ListenTogetherPage());
    } finally {
      services.roomPages--;
    }
  }

  @override
  Widget build(BuildContext context) {
    final listen = AppScope.of(context).listen;
    return ListenableBuilder(
      listenable: listen,
      builder: (context, _) => listen.feed != null
          ? _RoomView(listen: listen, feed: listen.feed!)
          : SubPage(
              title: '一起听',
              body: listen.active ? _InRoom(listen: listen) : _Lobby(listen: listen),
            ),
    );
  }
}

/// 出错时弹提示；没登录时去登录。
Future<void> _run(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } on RoomJoinException catch (e) {
    if (context.mounted) await _showJoinFailure(context, e);
  } on ApiException catch (e) {
    if (e.code == 301 && context.mounted) return LoginPage.open(context);
    AppScope.toast('$e');
  } catch (e) {
    AppScope.toast('操作失败：$e');
  }
}

/// 构建时用 `--dart-define=BUILD=` 传入的提交号，反馈问题时能看出装的是哪一版。
const _build = String.fromEnvironment('BUILD');
const _buildLine = _build == '' ? '' : '\n安装包：$_build';

/// 服务端没说明原因的入房失败：显示脱敏后的回执，方便复制反馈。
Future<void> _showJoinFailure(BuildContext context, RoomJoinException error) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('没能进入房间'),
    content: Text('${error.message}\n\n${error.detail}$_buildLine'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      FilledButton(
        onPressed: () async {
          await Clipboard.setData(
            ClipboardData(text: '${error.message}\n${error.detail}$_buildLine'),
          );
          AppScope.toast('已复制');
          if (context.mounted) Navigator.pop(context);
        },
        child: const Text('复制详情'),
      ),
    ],
  ),
);

/// 主理人房的标题，取消时返回 null。
Future<String?> _askRoomTitle(BuildContext context) {
  final name = AccountScope.of(context).profile?.nickname ?? '我';
  var title = '$name的房间';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('创建主理人房'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('这是真实的房间，其他人可能会看到并加入。'),
          const SizedBox(height: 16),
          TextFormField(
            initialValue: title,
            maxLength: 30,
            onChanged: (value) => title = value,
            decoration: const InputDecoration(labelText: '房间标题', border: OutlineInputBorder()),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            if (title.trim().isNotEmpty) Navigator.pop(context, title.trim());
          },
          child: const Text('创建'),
        ),
      ],
    ),
  );
}

/// 第一次进房时说明并请求后台运行，已经允许或问过就不再弹。
Future<void> _askBackground(BuildContext context, AppSettings settings) async {
  if (settings.backgroundAsked || await SystemMediaBridge.backgroundAllowed()) return;
  if (!context.mounted) return;
  settings.backgroundAsked = true;
  final allow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('允许在后台运行？'),
      content: const Text('熄屏或切到其他应用后，系统可能会结束播放，把你带离房间。允许后台运行可以减少这种情况，会多用一些电。以后可以在设置里修改。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('暂不')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('允许')),
      ],
    ),
  );
  if (allow == true) await SystemMediaBridge.requestBackground();
}

void _invite(String link) =>
    shareText('来和我一起听歌吧：$link', subject: '一起听', title: '邀请好友一起听', copied: '已复制邀请链接');

/// 链接对应的房间类型，用在加入前的提示里。
String? _linkKind(String text) {
  final link = ListenTogether.parseLink(text);
  if (link == null) return null;
  return link.follow
      ? '主理人房间'
      : link.multi
      ? '多人房间'
      : '双人房间';
}

class _Lobby extends StatefulWidget {
  const _Lobby({required this.listen});

  final ListenTogether listen;

  @override
  State<_Lobby> createState() => _LobbyState();
}

class _LobbyState extends State<_Lobby> {
  final _link = TextEditingController();

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isNotEmpty) setState(() => _link.text = text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final listen = widget.listen;
    final loggedIn = AccountScope.of(context).isLoggedIn;
    final song = PlayerScope.of(context).current;
    final kind = _linkKind(_link.text);
    final busy = listen.busy;
    Future<void> start(Future<void> Function() action) async {
      if (!loggedIn) return LoginPage.open(context);
      // 进房后大厅会被房间页换掉，用导航器的 context 弹窗。
      final navigator = Navigator.of(context);
      final settings = AppScope.of(context).settings;
      await _run(context, action);
      if (listen.active && navigator.mounted) await _askBackground(navigator.context, settings);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
      children: [
        if (listen.ended case final reason?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(AppRadius.panel),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, color: scheme.onErrorContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(reason, style: TextStyle(color: scheme.onErrorContainer)),
                    ),
                    IconButton(
                      tooltip: '知道了',
                      color: scheme.onErrorContainer,
                      onPressed: () => setState(() => listen.ended = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ),
        _Hero(song: song),
        if (busy)
          const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        const _SectionTitle('开一个房间'),
        _ModeCard(
          icon: Icons.headphones_rounded,
          color: scheme.primaryContainer,
          onColor: scheme.onPrimaryContainer,
          title: '双人一起听',
          subtitle: '和一位好友互相同步，谁切歌、暂停、拖进度对方都会跟上。',
          onTap: busy ? null : () => start(listen.createRoom),
        ),
        const SizedBox(height: 10),
        _ModeCard(
          icon: Icons.groups_rounded,
          color: scheme.tertiaryContainer,
          onColor: scheme.onTertiaryContainer,
          title: '多人一起听',
          subtitle: song == null
              ? '先播放一首歌，再用它开一个多人房间。大家可以聊天、点歌排队。'
              : '从《${song.title}》开始，大家可以聊天、点歌排队。',
          onTap: busy || (loggedIn && song == null) ? null : () => start(listen.createMulti),
        ),
        const SizedBox(height: 10),
        _ModeCard(
          icon: Icons.podcasts_rounded,
          color: scheme.secondaryContainer,
          onColor: scheme.onSecondaryContainer,
          title: '主理人房（实验）',
          subtitle: song == null ? '先播放一首歌。你来放歌，大家跟着听、一起聊天。' : '用当前播放列表开房。你来放歌，大家跟着听、一起聊天。',
          onTap: busy || (loggedIn && song == null)
              ? null
              : () async {
                  if (!loggedIn) return LoginPage.open(context);
                  final title = await _askRoomTitle(context);
                  if (title != null && context.mounted) {
                    await start(() => listen.createFollow(title));
                  }
                },
        ),
        if (loggedIn)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: busy ? null : () => _run(context, listen.resumeMulti),
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('回到上次的多人房间'),
            ),
          ),
        const _SectionTitle('加入好友的房间'),
        Card.filled(
          margin: EdgeInsets.zero,
          color: scheme.surfaceContainer,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '粘贴网易云音乐里分享的一起听链接，支持双人、多人和主理人房间。',
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _link,
                  onChanged: (_) => setState(() {}),
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: '邀请链接或分享文字',
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.panel),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: IconButton(
                      tooltip: '粘贴',
                      onPressed: _paste,
                      icon: const Icon(Icons.content_paste_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: Durations.short4,
                        child: Text(
                          key: ValueKey(kind),
                          _link.text.trim().isEmpty
                              ? ''
                              : kind == null
                              ? '不是一起听的邀请链接'
                              : '识别为$kind',
                          style: text.labelMedium?.copyWith(
                            color: kind == null ? scheme.error : scheme.primary,
                          ),
                        ),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: busy || kind == null
                          ? null
                          : () => start(() => listen.join(_link.text)),
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('加入'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.song});

  final Song? song;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final song = this.song;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, scheme.tertiaryContainer],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '和好友一起听',
                  style: text.headlineSmall?.copyWith(
                    color: scheme.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  song == null ? '同一首歌，同一秒，不在一起也像在一起。' : '正在播放《${song.title}》',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (song != null)
            SizedBox.square(
              dimension: 64,
              child: CoverArt(
                palette: song.palette,
                seed: song.id,
                imageUrl: song.coverUrl,
                radius: AppRadius.panel,
              ),
            )
          else
            Icon(Icons.headphones_rounded, size: 52, color: scheme.onPrimaryContainer),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w600, color: context.scheme.onSurface),
    ),
  );
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.icon,
    required this.color,
    required this.onColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final enabled = onTap != null;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(AppRadius.panel),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Opacity(
          opacity: enabled ? 1 : 0.55,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: onColor),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 房间状态：云信连接、心跳是否正常。点按立即同步。
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.listen});

  final ListenTogether listen;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final bad = listen.struggling;
    final label =
        listen.heartbeatWarning ??
        (bad
            ? '同步失败，点击重试'
            : (listen.multi ? listen.pushed : listen.realtime)
            ? '实时同步'
            : listen.multi
            ? '定时同步'
            : '可手动同步');
    final color = bad
        ? scheme.error
        : (listen.multi ? listen.pushed : listen.realtime)
        ? Colors.green.shade600
        : scheme.outline;
    return Material(
      color: (bad ? scheme.errorContainer : scheme.surfaceContainerHighest).withValues(alpha: 0.8),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: listen.retrySync,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 8, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: bad ? scheme.onErrorContainer : scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 房间顶部：正在一起听的歌、状态、成员和提示。
class _NowCard extends StatelessWidget {
  const _NowCard({required this.listen, this.compact = false});

  final ListenTogether listen;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final player = PlayerScope.of(context);
    final song = player.current;
    final size = compact ? 48.0 : 72.0;
    final lock = listen.hosting
        ? '你是主理人'
        : listen.following
        ? '主理人控制播放'
        : listen.multi
        ? '房间统一播放'
        : listen.isHost
        ? '你是房主'
        : '已加入好友的房间';
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 8),
      padding: EdgeInsets.all(compact ? 10 : 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer.withValues(alpha: 0.7), scheme.surfaceContainer],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: song == null ? null : () => openNowPlaying(context),
                child: SizedBox.square(
                  dimension: size,
                  child: song == null
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(AppRadius.panel),
                          ),
                          child: Icon(Icons.music_note_rounded, color: scheme.onSurfaceVariant),
                        )
                      : CoverArt(
                          palette: song.palette,
                          seed: song.id,
                          imageUrl: song.coverUrl,
                          radius: AppRadius.panel,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song?.title ?? '等待房间播放',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (compact ? text.titleSmall : text.titleMedium)?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song?.artist ?? '房间开始放歌后会自动跟上',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Flexible(child: _StatusChip(listen: listen)),
                        const SizedBox(width: 8),
                        if (song != null)
                          IconButton.filledTonal(
                            visualDensity: VisualDensity.compact,
                            tooltip: player.isPlaying ? '暂停' : '播放',
                            onPressed: player.toggle,
                            icon: Icon(
                              player.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!compact) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                MemberAvatars(
                  users: listen.users,
                  size: 26,
                  ring: scheme.surfaceContainer,
                  background: scheme.secondaryContainer,
                  foreground: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Text(switch (listen.memberCount) {
                  final n? => '$n 人在听',
                  null => '一起在听',
                }, style: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                const Spacer(),
                Icon(
                  listen.multi ? Icons.lock_outline_rounded : Icons.sync_alt_rounded,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    lock,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ],
          _Notice(listen: listen),
        ],
      ),
    );
  }
}

/// 房间里刚发生的事（谁加入、切了歌），几秒后自动消失。
class _Notice extends StatelessWidget {
  const _Notice({required this.listen});

  final ListenTogether listen;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final notice = listen.notice;
    return AnimatedSize(
      duration: Durations.medium1,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: notice == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  Icon(Icons.campaign_outlined, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      notice,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

void _roomMenu(BuildContext context, ListenTogether listen) {
  final multi = listen.multi;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        children: [
          Text(switch ((listen.following, listen.memberCount)) {
            (true, final n?) => '主理人和部分听友 · 共 $n 人在线',
            (true, null) => '主理人和部分听友',
            (false, final n) => '房间里的听友 · $n',
          }, style: Theme.of(sheet).textTheme.titleMedium),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [for (final u in listen.users) _Member(user: u)],
          ),
          const Divider(height: 32),
          if (listen.inviteLink case final link?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_add_alt_1_rounded),
              title: const Text('邀请好友'),
              onTap: () {
                Navigator.pop(sheet);
                _invite(link);
              },
            ),
          if (listen.followUrl case final url?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('在网易云音乐中打开'),
              onTap: () {
                Navigator.pop(sheet);
                openUrl(url);
              },
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('立即同步'),
            onTap: () {
              Navigator.pop(sheet);
              listen.retrySync();
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout_rounded, color: Theme.of(sheet).colorScheme.error),
            title: Text(
              listen.isHost && !multi ? '结束房间' : '退出房间',
              style: TextStyle(color: Theme.of(sheet).colorScheme.error),
            ),
            onTap: listen.busy
                ? null
                : () {
                    Navigator.pop(sheet);
                    _run(context, listen.leave);
                  },
          ),
        ],
      ),
    ),
  );
}

class _RoomView extends StatelessWidget {
  const _RoomView({required this.listen, required this.feed});
  final ListenTogether listen;
  final RoomFeed feed;

  @override
  Widget build(BuildContext context) {
    final colors = context.scheme;
    final link = listen.inviteLink;
    return Scaffold(
      appBar: AppBar(
        title: Text(feed.follow ? '主理人一起听' : '多人一起听'),
        actions: [
          if (link != null)
            IconButton(
              tooltip: '邀请好友',
              onPressed: () => _invite(link),
              icon: const Icon(Icons.person_add_alt_1_rounded),
            ),
          TextButton(
            onPressed: () => _roomMenu(context, listen),
            child: MemberAvatars(
              users: listen.users,
              size: 26,
              ring: colors.surface,
              background: colors.secondaryContainer,
              foreground: colors.onSecondaryContainer,
            ),
          ),
          IconButton(
            tooltip: '房间详情',
            onPressed: () => _roomMenu(context, listen),
            icon: const Icon(Icons.more_vert_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              // 键盘弹起或横屏时收起成员行，给聊天留出空间。
              if (box.maxHeight > 300) _NowCard(listen: listen, compact: box.maxHeight < 560),
              Expanded(
                child: RoomPanel(key: ObjectKey(feed), feed: feed),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 双人房：两人互相同步，没有聊天和点歌分页。
class _InRoom extends StatelessWidget {
  const _InRoom({required this.listen});

  final ListenTogether listen;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final link = listen.inviteLink;
    final alone = listen.users.length < 2;
    return ListView(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 120),
      children: [
        _NowCard(listen: listen),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('房间里的人', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 18,
                runSpacing: 12,
                children: [
                  for (final u in listen.users) _Member(user: u),
                  if (alone)
                    SizedBox(
                      width: 64,
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 28,
                            backgroundColor: scheme.surfaceContainerHigh,
                            child: Icon(
                              Icons.hourglass_empty_rounded,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '等待好友',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(AppRadius.panel),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.tips_and_updates_outlined, size: 20, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        alone ? '把邀请链接发给好友，对方用网易云音乐或本应用打开即可加入。' : '你们谁切歌、暂停、拖进度，都会同步给对方。',
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (link != null && listen.isHost) ...[
                FilledButton.icon(
                  onPressed: () => _invite(link),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('邀请好友'),
                ),
                const SizedBox(height: 10),
              ],
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
                onPressed: listen.busy ? null : () => _run(context, listen.leave),
                icon: const Icon(Icons.logout_rounded),
                label: Text(listen.isHost ? '结束房间' : '退出房间'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Member extends StatelessWidget {
  const _Member({required this.user});

  final SocialUser user;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final url = user.avatarUrl;
    return SizedBox(
      width: 64,
      child: Column(
        children: [
          Tooltip(
            message: '查看${user.nickname}的主页',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: user.userId > 0
                  ? () => openUser(context, user.userId, name: user.nickname)
                  : null,
              child: CircleAvatar(
                radius: 28,
                backgroundColor: scheme.secondaryContainer,
                foregroundImage: url == null ? null : retryImage(url),
                child: Text(
                  user.nickname.isEmpty ? '?' : user.nickname.characters.first,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            user.nickname,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 播放页底部的一起听条：只在房间里时出现。显示成员和状态，可以邀请好友、退出房间，点条本身打开一起听页面。
///
/// 不在房间里时只占一段空白，让播放控制区离底部留够距离。
class ListenTogetherBar extends StatelessWidget {
  const ListenTogetherBar({super.key, this.idleGap = defaultIdleGap});

  /// 不在房间里时默认留的空白高度。
  static const defaultIdleGap = 56.0;

  /// 不在房间里时留的空白高度。播放控制收起时传 0，不留空白。
  final double idleGap;

  @override
  Widget build(BuildContext context) {
    final listen = AppScope.of(context).listen;
    return ListenableBuilder(
      listenable: listen,
      builder: (context, _) => AnimatedSize(
        duration: Durations.medium2,
        curve: Easing.emphasizedDecelerate,
        alignment: Alignment.topCenter,
        child: listen.active
            ? Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: _BarBody(listen: listen),
              )
            : SizedBox(height: idleGap, width: double.infinity),
      ),
    );
  }
}

class _BarBody extends StatelessWidget {
  const _BarBody({required this.listen});

  final ListenTogether listen;

  @override
  Widget build(BuildContext context) {
    final n = listen.memberCount ?? 0;
    final link = listen.inviteLink;
    final status =
        listen.heartbeatWarning ??
        listen.notice ??
        (listen.struggling
            ? '同步失败，请手动刷新'
            : listen.multi
            ? '多人一起听'
            : listen.isHost
            ? '你是房主'
            : '已加入好友的房间');
    const fg = Colors.white;
    const sub = Colors.white60;
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => ListenTogetherPage.open(context),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              const SizedBox(width: 12),
              MemberAvatars(
                users: listen.users,
                ring: Colors.black,
                background: Colors.white24,
                foreground: Colors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n > 0 ? '一起听 · $n 人' : '一起听',
                      maxLines: 1,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: fg),
                    ),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: listen.struggling ? Colors.orangeAccent : sub,
                      ),
                    ),
                  ],
                ),
              ),
              if (listen.isHost && link != null)
                IconButton(
                  tooltip: '邀请好友',
                  color: fg,
                  onPressed: () => shareText(
                    '来和我一起听歌吧：$link',
                    subject: '一起听',
                    title: '邀请好友一起听',
                    copied: '已复制邀请链接',
                  ),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                ),
              IconButton(
                tooltip: listen.isHost && !listen.multi ? '结束房间' : '退出房间',
                color: fg,
                onPressed: listen.busy ? null : () => _run(context, listen.leave),
                icon: const Icon(Icons.logout_rounded),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一起听的成员头像：最多三个叠在一起，外面一圈 [ring] 色描边隔开。没有成员时显示耳机图标。
class MemberAvatars extends StatelessWidget {
  const MemberAvatars({
    super.key,
    required this.users,
    this.size = 32,
    this.ring = Colors.black26,
    this.background = Colors.white24,
    this.foreground = Colors.white,
  });

  final List<SocialUser> users;
  final double size;
  final Color ring;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final shown = users.take(3).toList();
    if (shown.isEmpty) {
      return SizedBox(
        width: size,
        child: Icon(Icons.headphones_rounded, color: foreground, size: size * 0.75),
      );
    }
    final step = size * 0.62;
    final border = size < 28 ? 1.5 : 2.0;
    return SizedBox(
      width: size + step * (shown.length - 1),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                padding: EdgeInsets.all(border),
                decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
                child: CircleAvatar(
                  radius: size / 2 - border,
                  backgroundColor: background,
                  foregroundImage: switch (shown[i].avatarUrl) {
                    final url? => retryImage(url),
                    null => null,
                  },
                  child: Text(
                    shown[i].nickname.isEmpty ? '?' : shown[i].nickname.characters.first,
                    style: TextStyle(fontSize: size * 0.38, color: foreground),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
