import 'package:flutter/foundation.dart';

import '../../data/models.dart';

/// 高潮候选区间的检测来源。
enum HighlightSource {
  metadata,
  lyricTag,
  lyricRepeat,
  audio,
  fused;

  /// 是否来自明确的歌曲结构标记（如 TTML 的 Chorus 标签或服务端元数据）。
  bool get isExplicit => this == metadata || this == lyricTag;

  static HighlightSource? byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

/// 高潮分析的当前状态。
///
/// [completed] 表示分析任务已完成，不保证高潮判断一定准确；空结果同样是正常状态。
enum HighlightStatus {
  idle,
  analyzing,
  provisional,
  completed,
  unavailable;

  static HighlightStatus? byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

/// 一个高潮候选区间，统一使用全曲绝对时间坐标。
@immutable
class HighlightSegment {
  const HighlightSegment({
    required this.start,
    required this.end,
    required this.source,
    required this.score,
  });

  final Duration start;
  final Duration end;
  final HighlightSource source;

  /// 候选排序分数（通常在 0..1 之间），用于排序与去重，而非校准过的准确率。
  final double score;

  Duration get duration => end - start;

  Map<String, Object?> toJson() => {
    's': start.inMilliseconds,
    'e': end.inMilliseconds,
    'src': source.name,
    'score': double.parse(score.toStringAsFixed(4)),
  };

  static HighlightSegment? fromJson(Object? json) {
    if (json is! Map) return null;
    final s = json['s'];
    final e = json['e'];
    final src = HighlightSource.byName(json['src'] as String?);
    final score = json['score'];
    if (s is! int || e is! int || src == null || score is! num) return null;
    if (s < 0 || e <= s) return null;
    return HighlightSegment(
      start: Duration(milliseconds: s),
      end: Duration(milliseconds: e),
      source: src,
      score: score.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HighlightSegment &&
      other.start == start &&
      other.end == end &&
      other.source == source &&
      (other.score - score).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(start, end, source, (score * 1e4).round());

  @override
  String toString() =>
      'HighlightSegment(${start.inMilliseconds}ms..${end.inMilliseconds}ms, '
      'source: ${source.name}, score: ${score.toStringAsFixed(2)})';
}

/// 一首歌的高潮分析结果。
@immutable
class HighlightResult {
  const HighlightResult({
    required this.songId,
    required this.status,
    required this.segments,
    this.version = currentVersion,
    this.songDuration,
    this.analyzedDuration,
    this.lyricSource,
    this.fingerprint,
    this.complete = true,
  });

  static const int currentVersion = 1;

  factory HighlightResult.empty(
    String songId, {
    HighlightStatus status = HighlightStatus.idle,
    Duration? songDuration,
  }) => HighlightResult(
    songId: songId,
    status: status,
    segments: const [],
    songDuration: songDuration,
    complete: status == HighlightStatus.completed || status == HighlightStatus.unavailable,
  );

  final String songId;
  final HighlightStatus status;
  final List<HighlightSegment> segments;
  final int version;
  final Duration? songDuration;
  final Duration? analyzedDuration;
  final LyricSource? lyricSource;
  final String? fingerprint;
  final bool complete;

  bool get hasSegments => segments.isNotEmpty;

  Map<String, Object?> toJson() => {
    'v': version,
    'id': songId,
    'status': status.name,
    'segs': [for (final s in segments) s.toJson()],
    if (songDuration != null) 'dur': songDuration!.inMilliseconds,
    if (analyzedDuration != null) 'analyzed': analyzedDuration!.inMilliseconds,
    if (lyricSource != null) 'lsrc': lyricSource!.name,
    if (fingerprint != null) 'fp': fingerprint,
    'complete': complete,
  };

  static HighlightResult? fromJson(Object? json) {
    if (json is! Map) return null;
    final v = json['v'];
    final id = json['id'];
    final status = HighlightStatus.byName(json['status'] as String?);
    final rawSegs = json['segs'];
    if (v != currentVersion || id is! String || status == null || rawSegs is! List) return null;
    final segments = <HighlightSegment>[];
    for (final item in rawSegs) {
      final seg = HighlightSegment.fromJson(item);
      if (seg == null) return null;
      segments.add(seg);
    }
    final dur = json['dur'];
    final analyzed = json['analyzed'];
    return HighlightResult(
      songId: id,
      status: status,
      segments: List.unmodifiable(segments),
      version: v as int,
      songDuration: dur is int && dur >= 0 ? Duration(milliseconds: dur) : null,
      analyzedDuration: analyzed is int && analyzed >= 0 ? Duration(milliseconds: analyzed) : null,
      lyricSource: LyricSource.byName(json['lsrc'] as String?),
      fingerprint: json['fp'] as String?,
      complete: json['complete'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HighlightResult &&
      other.songId == songId &&
      other.status == status &&
      other.version == version &&
      other.songDuration == songDuration &&
      other.analyzedDuration == analyzedDuration &&
      other.lyricSource == lyricSource &&
      other.fingerprint == fingerprint &&
      other.complete == complete &&
      listEquals(other.segments, segments);

  @override
  int get hashCode => Object.hash(
    songId,
    status,
    version,
    songDuration,
    analyzedDuration,
    lyricSource,
    fingerprint,
    complete,
    Object.hashAll(segments),
  );
}

/// 将全曲绝对时间坐标的高潮区间映射到当前播放时间轴（支持试听片段）。
///
/// - 未知时长（[playbackDuration] <= 0）时返回空列表。
/// - 试听范围 `[t0, t1]`：先与全曲区间 `[s, e]` 求交集 `[max(s, t0), min(e, t1)]`，
///   无交集则丢弃；有交集则减去 `t0` 并按 [playbackDuration] 钳制。
List<HighlightSegment> projectHighlightsForPlayback(
  List<HighlightSegment> segments, {
  required Duration playbackDuration,
  ({Duration start, Duration end})? trial,
}) {
  if (segments.isEmpty || playbackDuration <= Duration.zero) return const [];
  final maxUs = playbackDuration.inMicroseconds;
  final out = <HighlightSegment>[];
  for (final seg in segments) {
    int startUs;
    int endUs;
    if (trial != null) {
      final t0 = trial.start.inMicroseconds;
      final t1 = trial.end.inMicroseconds;
      if (t1 <= t0) continue;
      final interStart = seg.start.inMicroseconds > t0 ? seg.start.inMicroseconds : t0;
      final interEnd = seg.end.inMicroseconds < t1 ? seg.end.inMicroseconds : t1;
      if (interEnd <= interStart) continue;
      startUs = (interStart - t0).clamp(0, maxUs);
      endUs = (interEnd - t0).clamp(0, maxUs);
    } else {
      startUs = seg.start.inMicroseconds.clamp(0, maxUs);
      endUs = seg.end.inMicroseconds.clamp(0, maxUs);
    }
    if (endUs <= startUs) continue;
    out.add(
      HighlightSegment(
        start: Duration(microseconds: startUs),
        end: Duration(microseconds: endUs),
        source: seg.source,
        score: seg.score,
      ),
    );
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return List.unmodifiable(out);
}

/// 从已映射的候选区间中选出下一个要跳转的高潮：
/// 优先当前位置 [currentPosition] 之后的第一个候选；若没有则回到第一个。
HighlightSegment? pickNextHighlight(
  List<HighlightSegment> segments,
  Duration currentPosition, {
  Duration margin = const Duration(seconds: 1),
}) {
  if (segments.isEmpty) return null;
  final sorted = segments.toList()..sort((a, b) => a.start.compareTo(b.start));
  final threshold = currentPosition + margin;
  for (final seg in sorted) {
    if (seg.start > threshold) return seg;
  }
  return sorted.first;
}
