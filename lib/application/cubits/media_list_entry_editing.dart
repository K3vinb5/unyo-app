import 'package:collection/collection.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';

/// Shared rules for editing a list entry from the anime and manga details pages
/// (WP #167 review).
///
/// Both cubits edit the same [MediaListEntry] shape against the same user
/// provider, so the date range, the status vocabulary and the draft-rebasing
/// rule live here once instead of drifting between two copies.
abstract final class MediaListEntryEditing {
  /// The six unified statuses every tracker write path accepts.
  static const Set<String> unifiedStatuses = <String>{
    'CURRENT',
    'PLANNING',
    'COMPLETED',
    'REPEATING',
    'PAUSED',
    'DROPPED',
  };

  /// Earliest date the editor's date picker allows (1970-01-01).
  static DateTime firstAllowedDate() => DateTime(1970, 1, 1);

  /// Latest date the editor's date picker allows (today plus one year).
  static DateTime lastAllowedDate() {
    final DateTime now = DateTime.now();
    return DateTime(now.year + 1, now.month, now.day);
  }

  static String normalizedStatus(String status) =>
      status.toUpperCase().replaceAll(' ', '_');

  static bool isKnownStatus(String status) =>
      unifiedStatuses.contains(normalizedStatus(status));

  static MediaListEntryModel asModel(MediaListEntry entry) {
    if (entry is MediaListEntryModel) return entry;
    return MediaListEntryModel(
      progress: entry.progress,
      progressVolumes: entry.progressVolumes,
      score: entry.score,
      repeat: entry.repeat,
      status: entry.status,
      startedAt: entry.startedAt,
      completedAt: entry.completedAt,
    );
  }

  /// Applies only the fields the user actually changed in [draft] onto the
  /// live [current] entry, so untouched progress/volumes/dates/repeat survive a
  /// save after a retried read or a repeated save after a failed write.
  static MediaListEntryModel mergeDraftOntoEntry({
    required MediaListEntry current,
    required MediaListEntry draft,
    required MediaListEntry baseline,
  }) {
    MediaListEntryModel merged = asModel(current);
    if (draft.progress != baseline.progress) merged = merged.copyWith(progress: draft.progress);
    if (draft.progressVolumes != baseline.progressVolumes) {
      merged = merged.copyWith(progressVolumes: draft.progressVolumes);
    }
    if (draft.score != baseline.score) merged = merged.copyWith(score: draft.score);
    if (draft.repeat != baseline.repeat) merged = merged.copyWith(repeat: draft.repeat);
    if (normalizedStatus(draft.status) != normalizedStatus(baseline.status)) {
      merged = merged.copyWith(status: draft.status);
    }
    if (!const ListEquality<String>().equals(draft.startedAt, baseline.startedAt)) {
      merged = merged.copyWith(startedAt: draft.startedAt);
    }
    if (!const ListEquality<String>().equals(draft.completedAt, baseline.completedAt)) {
      merged = merged.copyWith(completedAt: draft.completedAt);
    }
    return merged;
  }
}
