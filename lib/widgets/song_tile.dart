import 'package:flutter/material.dart';

import '../data/format.dart';
import '../data/models.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';
import '../pages/library/song_actions.dart';
import 'copy_sheet.dart';
import 'cover_art.dart';
import 'signal_mark.dart';

/// 歌曲列表的一行。正在播放的那首标题高亮；长按选择复制歌名或歌手。
class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.index,
    this.trailing,
    this.onRemove,
    this.selected,
    this.footer,
    this.showOrigin = false,
  });

  final Song song;

  /// 点这一行。多选时是勾选 / 取消勾选。
  final VoidCallback onTap;

  /// 「更多」菜单里的「从歌单中删除」；为 null 时不显示这一项。
  final VoidCallback? onRemove;

  /// 多选模式下是否选中；为 null 表示不在多选模式（显示「更多」按钮）。
  final bool? selected;

  /// 歌手那一行下面再加的一行，例如共建歌单里「谁添加的」。
  final Widget? footer;

  /// 序号（从 1 开始）。为 null 时不显示。
  final int? index;

  /// 歌手前显示「原唱」/「翻唱」标签。只有搜索结果打开，用来区分同名的不同版本。
  final bool showOrigin;

  /// 替代右侧时长显示的文字（如播放次数）。
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final playing = PlayerScope.of(context).current?.id == song.id;
    final titleColor = playing ? context.colors.accent : context.colors.textPrimary;
    return InkWell(
      onTap: onTap,
      onLongPress: selected == null ? () => showCopySongSheet(context, song) : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, selected == null ? 0 : 16, 8),
        child: Row(
          children: [
            if (selected case final checked?)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  color: checked ? context.colors.accent : context.colors.textMuted,
                ),
              ),
            if (index != null)
              SizedBox(
                width: 32,
                child: playing
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox.square(dimension: 18, child: SignalMark()),
                      )
                    : Text(
                        '$index',
                        style: TextStyle(color: context.colors.textMuted, fontSize: 13),
                      ),
              ),
            SizedBox(
              width: 48,
              child: CoverArt(
                palette: song.palette,
                seed: song.id,
                imageUrl: song.coverUrl,
                radius: AppRadius.cover,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: song.title,
                      children: [
                        if (song.subtitle case final s?)
                          TextSpan(
                            text: '  $s',
                            style: TextStyle(color: context.colors.textMuted),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      color: titleColor,
                      fontWeight: playing ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (song.origin.label case final label? when showOrigin) ...[
                        OriginBadge(label, cover: song.origin == SongOrigin.cover),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          [song.artist, if (song.album.isNotEmpty) song.album].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  if (footer case final f?) ...[const SizedBox(height: 3), f],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              trailing ?? formatDuration(song.duration),
              style: TextStyle(fontSize: 12, color: context.colors.textMuted),
            ),
            if (selected == null)
              IconButton(
                tooltip: '更多',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.more_vert_rounded, color: context.colors.textSecondary),
                onPressed: () => showSongActions(context, song, onRemove: onRemove),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「原唱」/「翻唱」小标签，和网易云官方客户端一样放在歌手前面。
class OriginBadge extends StatelessWidget {
  const OriginBadge(this.text, {super.key, this.cover = false});

  final String text;

  /// 翻唱用橙色，和原唱的主题色区分开。
  final bool cover;

  /// 翻唱标签的颜色：浅色下深一点的橙，深色下亮一点的橙，都和蓝色主题色拉开。
  static Color coverColor(BuildContext context) => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFFFFA24C)
      : const Color(0xFFE07A10);

  @override
  Widget build(BuildContext context) {
    final color = cover ? coverColor(context) : context.scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(AppRadius.tag),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color, height: 1.3),
      ),
    );
  }
}
