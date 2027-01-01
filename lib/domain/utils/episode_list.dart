import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo/domain/utils/episode_numbering.dart';

/// The extension episode list together with the one numbering built from it.
/// Keeping them in one value means they cannot come apart.
class EpisodeList {
  EpisodeList._(this.episodes, this.numbering, this._rawNumbers, this._scanlators, this.total);

  factory EpisodeList.fromEpisodes(List<JSEpisode> episodes, {int? total}) {
    final List<JSEpisode> frozen = List<JSEpisode>.unmodifiable(episodes);
    if (frozen.isEmpty) return empty;
    final List<num> raw = <num>[for (final JSEpisode episode in frozen) episode.getEpisode_number()];
    final List<String?> scanlators = <String?>[for (final JSEpisode episode in frozen) _scanlatorOf(episode)];
    return EpisodeList._(
      frozen,
      EpisodeNumbering(raw, total: total),
      List<num>.unmodifiable(raw),
      List<String?>.unmodifiable(scanlators),
      total != null && total > 0 ? total : null,
    );
  }

  static final EpisodeList empty = EpisodeList._(
    const <JSEpisode>[],
    EpisodeNumbering.empty,
    const <num>[],
    const <String?>[],
    null,
  );

  final List<JSEpisode> episodes;
  final EpisodeNumbering numbering;
  final List<num> _rawNumbers;
  final List<String?> _scanlators;
  final int? total;

  int get length => episodes.length;
  bool get isEmpty => episodes.isEmpty;
  bool get isNotEmpty => episodes.isNotEmpty;
  JSEpisode operator [](int index) => episodes[index];

  /// Whether the title has one episode, such as a movie. A list with one entry
  /// is no proof: it may hold only the newest episode of a show.
  bool get isSingleEpisode =>
      total == 1 || (total == null && length == 1 && (numbering.extensionNumberAt(0) ?? 1) == 1);

  /// Rebuilds the numbering once when the title's total becomes known.
  EpisodeList withTotal(int? newTotal) {
    if (episodes.isEmpty) return empty;
    if ((newTotal != null && newTotal > 0 ? newTotal : null) == total) return this;
    return EpisodeList.fromEpisodes(episodes, total: newTotal);
  }

  static String? _scanlatorOf(JSEpisode episode) {
    try {
      return episode.getScanlator()?.toDartString();
    } catch (_) {
      return null;
    }
  }

  /// Next/previous distinct episode, preferring the same scanlator/dub, from
  /// the groups read once when the list was built.
  int? adjacentTo(int index, {bool forward = true}) {
    if (index < 0 || index >= _scanlators.length) return null;
    final String? group = _scanlators[index];
    if (group == null || group.isEmpty) {
      return numbering.adjacentTo(index, forward: forward);
    }
    return numbering.adjacentTo(
      index,
      forward: forward,
      sameGroup: (int candidate) => _scanlators[candidate] == group,
    );
  }

  /// Display label for the entry at [index]: the title episode number without
  /// ".0"; for an extra (numberAt == 0) its name or the extension's number.
  String labelAt(int index) {
    final num number = numbering.numberAt(index);
    if (number > 0) return EpisodeNumbering.format(number);
    if (index < 0 || index >= episodes.length) return '0';
    try {
      final String name = episodes[index].getName().toDartString().trim();
      if (name.isNotEmpty) return name;
    } catch (_) {}
    return EpisodeNumbering.format(_rawNumbers[index]);
  }

  /// The rows to render: the list's whole episode numbers, continued after
  /// the highest one up to [count] when more episodes are known.
  List<int> rowNumbers({required int count}) {
    if (count <= 0) return const <int>[];
    final List<int> labels = <int>[...numbering.wholeNumbers];
    if (labels.isEmpty) return <int>[for (int i = 1; i <= count; i++) i];
    if (labels.last >= count) return labels;
    for (int next = labels.last + 1; next <= count; next++) {
      labels.add(next);
    }
    return labels;
  }
}
