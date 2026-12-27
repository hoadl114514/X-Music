import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/netease_api.dart';
import '../app/app.dart';
import '../data/models.dart';
import '../state/account_controller.dart';
import '../state/listen_together.dart';
import '../state/player_controller.dart';
import '../state/room_feed.dart';
import '../theme/app_theme.dart';

import '../widgets/cover_art.dart';
import '../widgets/retry_image.dart';
import '../widgets/share.dart';
import 'login_page.dart';
import 'music/nav.dart';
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
  } on ApiException catch (e) {
    if (e.code == 301 && context.mounted) return LoginPage.open(context);
    AppScope.toast('$e');
  } catch (e) {
    AppScope.toast('操作失败：$e');
  }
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
    final valid = ListenTogether.parseLink(_link.text) != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Card(
          color: scheme.primaryContainer,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.headphones_rounded, size: 36, color: scheme.onPrimaryContainer),
                const SizedBox(height: 12),
                Text('开一个房间', style: text.titleLarge?.copyWith(color: scheme.onPrimaryContainer)),
                const SizedBox(height: 4),
                Text(
                  '你放什么，好友就听什么。好友用网易云音乐打开邀请链接即可加入。',
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: listen.busy
                      ? null
                      : () => loggedIn ? _run(context, listen.createRoom) : LoginPage.open(context),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(loggedIn ? '创建房间' : '登录后创建'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: listen.busy ? null : () => _run(context, listen.createMulti),
                  icon: const Icon(Icons.groups_outlined),
                  label: const Text('创建多人房间'),
                ),
                if (loggedIn)
                  TextButton(
                    onPressed: listen.busy ? null : () => _run(context, listen.resumeMulti),
                    child: const Text('继续已有多人房间'),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('加入好友的房间', style: text.titleLarge?.copyWith(color: scheme.onSurface)),
                const SizedBox(height: 4),
                Text(
                  '粘贴好友发来的一起听邀请链接。加入后会跟上房间正在放的歌和进度。',
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _link,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'https://st.music.163.com/listen-together/…',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: '粘贴',
                      onPressed: _paste,
                      icon: const Icon(Icons.content_paste_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: listen.busy || !valid
                      ? null
                      : () => _run(context, () => listen.join(_link.text)),
                  child: const Text('加入'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoomView extends StatelessWidget {
  const _RoomView({required this.listen, required this.feed});
  final ListenTogether listen;
  final RoomFeed feed;

  void _details(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(feed.follow ? '主理人和部分听友' : '房间里的听友', style: Theme.of(sheet).textTheme.titleMedium),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final u in listen.users) _Member(user: u)],
            ),
            const Divider(height: 32),
            if (listen.inviteLink case final link?)
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('邀请好友'),
                onTap: () {
                  Navigator.pop(sheet);
                  shareText('来和我一起听歌吧：$link', subject: '一起听', title: '邀请好友一起听', copied: '已复制邀请链接');
                },
              ),
            if (listen.followUrl case final url?)
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('在网易云音乐中打开'),
                onTap: () {
                  Navigator.pop(sheet);
                  openUrl(url);
                },
              ),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('退出房间'),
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

  @override
  Widget build(BuildContext context) {
    final song = PlayerScope.of(context).current;
    final colors = context.scheme;
    final text = Theme.of(context).textTheme;
    final status =
        listen.heartbeatWarning ??
        (listen.struggling
            ? '同步失败，点击重试'
            : listen.realtime
            ? '实时同步'
            : '定时同步');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(feed.follow ? '主理人一起听' : '多人一起听', style: text.titleMedium),
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 7,
                  color: listen.struggling
                      ? colors.error
                      : listen.realtime
                      ? colors.primary
                      : colors.outline,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: listen.retrySync,
            tooltip: '手动同步',
            icon: const Icon(Icons.refresh_rounded),
          ),
          TextButton(
            onPressed: () => _details(context),
            child: MemberAvatars(users: listen.users, size: 26, ring: colors.surface),
          ),
          IconButton(
            tooltip: '房间详情',
            onPressed: () => _details(context),
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              if (song != null && box.maxHeight > 350)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 42,
                        child: CoverArt(
                          palette: song.palette,
                          seed: song.id,
                          imageUrl: song.coverUrl,
                          radius: 10,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              style: text.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              song.artist,
                              style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.graphic_eq_rounded, color: colors.primary),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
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

class _InRoom extends StatelessWidget {
  const _InRoom({required this.listen});

  final ListenTogether listen;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final text = Theme.of(context).textTheme;
    final song = PlayerScope.of(context).current;
    final link = listen.inviteLink;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          listen.isHost ? '你是房主' : '已加入好友的房间',
          style: text.titleMedium?.copyWith(color: scheme.primary),
        ),
        const SizedBox(height: 4),
        Text(
          '你和好友谁切歌、暂停、拖进度，都会同步给对方。',
          style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        Row(
          children: [
            Icon(
              listen.realtime ? Icons.bolt : Icons.sync_disabled,
              size: 18,
              color: scheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                listen.realtime
                    ? '云信已连接'
                    : listen.multi
                    ? '云信未连接，定时同步中'
                    : '实时同步未连接，可手动同步',
              ),
            ),
            IconButton(
              onPressed: listen.retrySync,
              tooltip: '手动同步',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (listen.notice case final message?)
          Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (listen.struggling) ...[
          const SizedBox(height: 8),
          Text('同步失败，请手动刷新', style: text.bodySmall?.copyWith(color: scheme.error)),
        ],
        const SizedBox(height: 20),
        Text('房间里的人', style: text.titleSmall?.copyWith(color: scheme.onSurface)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 12,
          children: [for (final u in listen.users) _Member(user: u)],
        ),
        const SizedBox(height: 24),
        if (song != null)
          Card(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(AppRadius.panel)),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.all(12),
              leading: SizedBox(
                width: 56,
                child: CoverArt(
                  palette: song.palette,
                  seed: song.id,
                  imageUrl: song.coverUrl,
                  radius: AppRadius.small,
                ),
              ),
              title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text('正在一起听', style: TextStyle(color: scheme.primary)),
            ),
          ),
        if (listen.isHost && link != null) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () =>
                shareText('来和我一起听歌吧：$link', subject: '一起听', title: '邀请好友一起听', copied: '已复制邀请链接'),
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: const Text('邀请好友'),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: listen.busy ? null : () => _run(context, listen.leave),
          icon: const Icon(Icons.logout_rounded),
          label: Text(listen.isHost && !listen.multi ? '结束房间' : '退出房间'),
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
          CircleAvatar(
            radius: 28,
            backgroundColor: scheme.secondaryContainer,
            foregroundImage: url == null ? null : retryImage(url),
            child: Text(
              user.nickname.isEmpty ? '?' : user.nickname.characters.first,
              style: TextStyle(color: scheme.onSecondaryContainer),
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
    final n = listen.users.length;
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
