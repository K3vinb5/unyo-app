import 'package:unyo_lib/jmodels/jsepisode.dart';

/// Namespace for the episode-number → extension-list-index resolution used
/// when opening the anime server selection drawer and when recording progress.
/// The methods are static so every call site names where the resolution logic
/// lives.
class EpisodeIndex {
  /// The number of episodes the title is known to have, used to recognise an
  /// extension list that continues the numbering from earlier seasons.
  ///
  /// A known total wins; when the total is unknown the number aired so far
  /// ([nextAiringEpisode] - 1) is used when it is known. Returns null when
  /// neither is known.
  static int? knownCount({required int totalEpisodes, required int nextAiringEpisode}) {
    if (totalEpisodes > 0) return totalEpisodes;
    if (nextAiringEpisode > 1) return nextAiringEpisode - 1;
    return null;
  }

  /// Resolves a [episodeNumber] against the episode list returned by the
  /// selected extension and returns the index of that episode inside that list.
  static int resolveExtensionEpisodeIndex(
    List<JSEpisode> episodes,
    num episodeNumber, {
    int? knownEpisodeCount,
  }) {
    return resolveEpisodeIndexFromNumbers(
      episodes.map((episode) => episode.getEpisode_number()).toList(growable: false),
      episodeNumber,
      knownEpisodeCount: knownEpisodeCount,
    );
  }

  /// Pure index resolution logic behind [resolveExtensionEpisodeIndex], kept
  /// separate so it can be tested without instantiating JNI objects.
  ///
  /// Rules:
  /// * no numbers set in the list: use the position (`episodeNumber - 1`);
  /// * every real number in the list is greater than the title's known episode
  ///   count: the extension continues the numbering from earlier seasons, so
  ///   episode n is number `(lowest + n - 1)`;
  /// * otherwise the real number is authoritative and a missing number is -1.
  static int resolveEpisodeIndexFromNumbers(
    List<num> episodeNumbers,
    num episodeNumber, {
    int? knownEpisodeCount,
  }) {
    final _Numbering numbering = _Numbering.of(episodeNumbers, knownEpisodeCount);
    if (!numbering.numbered) {
      final double position = episodeNumber.toDouble() - 1;
      if (position.isNaN || position != position.truncateToDouble()) return -1;
      final int index = position.toInt();
      if (index >= 0 && index < episodeNumbers.length) return index;
      return -1;
    }
    final num target = numbering.continuation
        ? numbering.lowest + episodeNumber - 1
        : episodeNumber;
    return episodeNumbers.indexWhere((num number) => number > 0 && number == target);
  }

  /// The inverse: the episode number of the entry at [index], used for the
  /// header and as watched progress. A list numbered from episode 1 may also
  /// hold extras such as a preview numbered 0, so its position says nothing;
  /// a continuation-season list is converted back to the title's numbering.
  static num episodeNumberAt(
    List<num> episodeNumbers,
    int index, {
    int? knownEpisodeCount,
  }) {
    if (index < 0 || index >= episodeNumbers.length) return index + 1;
    final _Numbering numbering = _Numbering.of(episodeNumbers, knownEpisodeCount);
    if (!numbering.numbered) return index + 1;
    final num number = episodeNumbers[index];
    if (number <= 0) return 0;
    final num resolved = numbering.continuation ? number - numbering.lowest + 1 : number;
    return _normalize(resolved);
  }


  /// The index of the next (or previous) distinct episode number, skipping
  /// other dubs of the same episode and preferring the same scanlator/dub when
  /// the extension provides one.
  static int? adjacentEpisodeIndex(
    List<JSEpisode> episodes,
    int currentIndex, {
    int? knownEpisodeCount,
    bool forward = true,
  }) {
    if (currentIndex < 0 || currentIndex >= episodes.length) return null;
    final List<num> numbers = episodes.map((episode) => episode.getEpisode_number()).toList(growable: false);
    final num currentNumber = episodeNumberAt(
      numbers,
      currentIndex,
      knownEpisodeCount: knownEpisodeCount,
    );
    final int step = forward ? 1 : -1;
    int scan = currentIndex + step;
    while (scan >= 0 && scan < episodes.length) {
      final num number = episodeNumberAt(numbers, scan, knownEpisodeCount: knownEpisodeCount);
      if (number != currentNumber) {
        final List<int> candidates = <int>[
          for (int i = 0; i < episodes.length; i++)
            if (episodeNumberAt(numbers, i, knownEpisodeCount: knownEpisodeCount) == number) i,
        ];
        final String? currentScanlator = _scanlatorOf(episodes[currentIndex]);
        if (currentScanlator != null && currentScanlator.isNotEmpty) {
          final List<int> sameScanlator = candidates
              .where((int index) => _scanlatorOf(episodes[index]) == currentScanlator)
              .toList(growable: false);
          if (sameScanlator.isNotEmpty) return _closest(sameScanlator, currentIndex, step);
        }
        return _closest(candidates, currentIndex, step);
      }
      scan += step;
    }
    return null;
  }

  static int _closest(List<int> candidates, int currentIndex, int step) {
    int best = candidates.first;
    int bestDistance = (best - currentIndex).abs();
    for (final int candidate in candidates) {
      final int distance = (candidate - currentIndex).abs();
      if (distance < bestDistance || (distance == bestDistance && (candidate - best) * step > 0)) {
        best = candidate;
        bestDistance = distance;
      }
    }
    return best;
  }

  static String? _scanlatorOf(JSEpisode episode) {
    try {
      return episode.getScanlator()?.toDartString();
    } catch (_) {
      return null;
    }
  }

  /// Formats an episode number without a trailing `.0` for whole values.
  static String format(num number) => '${_normalize(number)}';

  static num _normalize(num value) {
    if (value is int) return value;
    final double doubleValue = value.toDouble();
    if (doubleValue == doubleValue.truncateToDouble()) return doubleValue.toInt();
    return doubleValue;
  }
}

class _Numbering {
  const _Numbering({required this.numbered, required this.continuation, this.lowest = 0});

  final bool numbered;
  final bool continuation;
  final num lowest;

  static _Numbering of(List<num> numbers, int? knownEpisodeCount) {
    final List<num> realNumbers = numbers.where((num number) => number > 0).toList(growable: false);
    if (realNumbers.isEmpty) {
      return const _Numbering(numbered: false, continuation: false);
    }
    if (knownEpisodeCount != null &&
        knownEpisodeCount > 0 &&
        realNumbers.every((num number) => number > knownEpisodeCount)) {
      num lowest = realNumbers.first;
      for (final num number in realNumbers) {
        if (number < lowest) lowest = number;
      }
      return _Numbering(numbered: true, continuation: true, lowest: lowest);
    }
    return const _Numbering(numbered: true, continuation: false);
  }
}
