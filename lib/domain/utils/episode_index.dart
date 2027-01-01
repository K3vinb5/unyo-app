import 'package:unyo_lib/jmodels/jsepisode.dart';

/// Namespace for the episode-number → extension-list-index resolution used
/// when opening the anime server selection drawer. The methods are static so
/// every call site names where the resolution logic lives.
class EpisodeIndex {
  /// Resolves a 1-based [episodeNumber] against the episode list returned by the
  /// selected extension and returns the index of that episode inside that list.
  ///
  /// The extension list is expected to be sorted by episode number (see
  /// `AnimeDetailsCubit._getEpisodesFromSelectedExtension`), but it is not
  /// guaranteed to start at 1 nor to be contiguous, so the episode number must
  /// never be used as an index directly.
  ///
  /// Resolution order:
  /// 1. exact match on the episode number;
  /// 2. by position (`episodeNumber - 1`), only when the list is not numbered
  ///    from episode 1: some extensions leave every number unset, others number
  ///    a later season on from the previous one;
  /// 3. `-1` when the episode is not part of the extension list.
  static int resolveExtensionEpisodeIndex(List<JSEpisode> episodes, int episodeNumber) {
    return resolveEpisodeIndexFromNumbers(
      episodes.map((episode) => episode.getEpisode_number().toInt()).toList(growable: false),
      episodeNumber,
    );
  }

  /// Pure index resolution logic behind [resolveExtensionEpisodeIndex], kept
  /// separate so it can be tested without instantiating JNI objects.
  static int resolveEpisodeIndexFromNumbers(List<int> episodeNumbers, int episodeNumber) {
    final int exactIndex = episodeNumbers.indexOf(episodeNumber);
    if (exactIndex != -1) return exactIndex;
    if (episodeNumbers.contains(1)) return -1;
    final int legacyIndex = episodeNumber - 1;
    if (legacyIndex >= 0 && legacyIndex < episodeNumbers.length) return legacyIndex;
    return -1;
  }

  /// The inverse: the 1-based episode number of the entry at [index], used as
  /// watched progress. A list numbered from episode 1 may also hold extras such
  /// as a preview numbered 0, so its position says nothing; any other list only
  /// has its position.
  static int episodeNumberAt(List<int> episodeNumbers, int index) {
    if (index >= 0 && index < episodeNumbers.length && episodeNumbers.contains(1)) {
      return episodeNumbers[index] < 0 ? 0 : episodeNumbers[index];
    }
    return index + 1;
  }
}
