/// What the entries of one extension episode list stand for in the title's own
/// numbering.
///
/// Built once when the list is loaded and shared by everything that needs an
/// episode number (rows, opening, header, next/previous, torrent files, list
/// progress), so that none of them can disagree.
///
/// Extension lists come in any order, may start above 1, have gaps, fractions
/// (12.5), several dubs of one episode, extras (0 or -1) or no numbers at all.
///
/// - No number set: entries count by position.
/// - Every whole number is above the title's total: the extension counts on
///   from earlier seasons, so its lowest whole number is episode 1.
/// - Otherwise the extension's numbers are the title's numbers.
class EpisodeNumbering {
  /// [total] is the title's final episode count, or null when unknown. The
  /// number aired so far is no substitute: it changes while a season airs, and
  /// extensions often have an episode before the metadata does.
  factory EpisodeNumbering(Iterable<num> extensionNumbers, {int? total}) {
    final List<num> raw = List<num>.unmodifiable(extensionNumbers);
    final int? knownTotal = total != null && total > 0 ? total : null;
    num? lowest;
    for (final num number in raw) {
      if (_isEpisode(number) && _isWhole(number) && (lowest == null || number < lowest)) {
        lowest = number;
      }
    }
    final bool continuesEarlierSeasons = knownTotal != null && lowest != null && lowest > knownTotal;
    return EpisodeNumbering._(
      raw,
      byPosition: !raw.any(_isEpisode),
      offset: continuesEarlierSeasons ? lowest.toInt() - 1 : 0,
      total: knownTotal,
      // Without a total, a list that starts above 1 may be a later season or
      // simply lack the first episodes. It opens, but is not list progress.
      isProgressKnown: knownTotal != null || lowest == null || lowest <= 1,
    );
  }

  const EpisodeNumbering._(
    this._raw, {
    required bool byPosition,
    required int offset,
    required int? total,
    required bool isProgressKnown,
  })  : _byPosition = byPosition,
        _offset = offset,
        _total = total,
        _isProgressKnown = isProgressKnown;

  static const EpisodeNumbering empty = EpisodeNumbering._(
    <num>[],
    byPosition: true,
    offset: 0,
    total: null,
    isProgressKnown: false,
  );

  final List<num> _raw;
  final bool _byPosition;
  final int _offset;
  final int? _total;
  final bool _isProgressKnown;

  int get length => _raw.length;

  static bool _isEpisode(num number) => number.isFinite && number > 0;

  static bool _isWhole(num number) => number == number.truncateToDouble();

  static num _normalize(num number) => _isWhole(number) ? number.toInt() : number;

  /// Formats an episode number without a trailing `.0` for whole values.
  static String format(num number) {
    final num normalized = _normalize(number);
    return '$normalized';
  }

  /// The title's episode number of the entry at [index]; 0 for extras and for
  /// an [index] outside the list.
  num numberAt(int index) {
    if (index < 0 || index >= _raw.length) return 0;
    if (_byPosition) return index + 1;
    return _isEpisode(_raw[index]) ? _normalize(_raw[index] - _offset) : 0;
  }

  /// The number the extension itself gave the entry, null when it gave none.
  /// Torrent files of a later season may carry this one.
  num? extensionNumberAt(int index) {
    if (index < 0 || index >= _raw.length || !_isEpisode(_raw[index])) return null;
    return _normalize(_raw[index]);
  }

  /// The first entry for [episodeNumber], or -1 when the extension lacks it.
  int indexOf(num episodeNumber) {
    if (episodeNumber <= 0) return -1;
    for (int i = 0; i < _raw.length; i++) {
      if (numberAt(i) == episodeNumber) return i;
    }
    return -1;
  }

  /// The list progress to record after watching the entry at [index], or null
  /// when it is no whole episode of this title or its number is uncertain.
  int? progressAt(int index) {
    final num number = numberAt(index);
    final int? total = _total;
    if (!_isProgressKnown && !_byPosition) return null;
    if (number < 1 || !_isWhole(number) || (total != null && number > total)) return null;
    return number.toInt();
  }

  /// The entry of the next (or previous) distinct episode, never another dub of
  /// the same one. Among dubs the one for which [sameGroup] holds is preferred,
  /// then the first. After an extra comes the lowest episode. Null at the end.
  int? adjacentTo(int index, {bool forward = true, bool Function(int candidate)? sameGroup}) {
    final num current = numberAt(index);
    if (index < 0 || index >= _raw.length || (current <= 0 && !forward)) return null;
    num? target;
    for (int i = 0; i < _raw.length; i++) {
      final num number = numberAt(i);
      if (number <= 0 || (forward ? number <= current : number >= current)) continue;
      if (target == null || (forward ? number < target : number > target)) target = number;
    }
    if (target == null) return null;
    int? first;
    for (int i = 0; i < _raw.length; i++) {
      if (numberAt(i) != target) continue;
      if (sameGroup == null || sameGroup(i)) return i;
      first ??= i;
    }
    return first;
  }

  /// The whole episode numbers the list holds, ascending and without repeats.
  List<int> get wholeNumbers {
    final Set<int> numbers = <int>{
      for (int i = 0; i < _raw.length; i++)
        if (numberAt(i) > 0 && _isWhole(numberAt(i))) numberAt(i).toInt(),
    };
    return numbers.toList()..sort();
  }
}
