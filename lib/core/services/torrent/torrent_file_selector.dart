import 'package:path/path.dart' as path;
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';

/// Picks the file of a torrent that holds the requested episode.
class TorrentFileSelector {
  static const Set<String> _videoExtensions = <String>{
    '.mkv', '.mp4', '.avi', '.webm', '.mov', '.m4v', '.ts', '.m2ts', '.wmv', '.flv', '.mpg', '.mpeg', '.ogm',
  };

  /// Numbers in release names that are never an episode: season prefixes, CRCs,
  /// resolutions, codecs and bit depths.
  static final RegExp _noise = RegExp(
    r'\[[0-9a-f]{8}\]|\b\d{3,4}x\d{3,4}\b|\b\d{3,4}[pi]\b|\b[xh][. ]?26[45]\b|\b\d+-?bits?\b|\bs\d{1,2}(?=\s*e\d)',
  );

  static final RegExp _number = RegExp(
    r'(?:^|[^a-z0-9.])(?:e|ep|episode)?[ ._]*0*(\d+(?:\.\d+)?)(?:v\d+)?(?![0-9a-z])',
  );

  static String _cleanName(TorrentFileStat file) =>
      path.posix.basenameWithoutExtension(file.path).toLowerCase().replaceAll(_noise, ' ');

  /// The episode numbers carried by the video file names.
  static Set<num> episodeNumbersIn(List<TorrentFileStat> videos) {
    final Set<num> numbers = <num>{};
    for (final TorrentFileStat file in videos) {
      final String name = _cleanName(file);
      for (final RegExpMatch match in _number.allMatches(name)) {
        final num? parsed = num.tryParse(match.group(1)!);
        if (parsed != null && parsed > 0) numbers.add(parsed);
      }
    }
    return numbers;
  }

  static bool _matchesEpisode(TorrentFileStat file, num episodeNumber) {
    final String name = _cleanName(file);
    final String formatted = _format(episodeNumber);
    final RegExp target = RegExp(
      '(?:^|[^a-z0-9.])(?:e|ep|episode)?[ ._]*0*${RegExp.escape(formatted)}(?:v\\d+)?(?![0-9a-z])',
    );
    return target.hasMatch(name);
  }

  static String _format(num value) {
    if (value is int) return '$value';
    final double parsed = value.toDouble();
    if (parsed == parsed.truncateToDouble()) return '${parsed.toInt()}';
    return '$parsed';
  }

  /// Returns the id of the file for the episode at the 0-based [episodeIndex].
  ///
  /// [episodeNumber] is the title's episode number (which need not match the
  /// list position); when omitted the position is used as the number.
  ///
  /// Order: the only video file; the one video whose name carries the episode
  /// number; the video at that position when the names carry no numbers. When
  /// names carry numbers but none matches, throws a readable error instead of
  /// playing another episode. [files] must not be empty.
  static int select(List<TorrentFileStat> files, int episodeIndex, {num? episodeNumber}) {
    final List<TorrentFileStat> videos = files
        .where((TorrentFileStat file) => _videoExtensions.contains(path.posix.extension(file.path).toLowerCase()))
        .toList(growable: false);
    if (videos.isEmpty) return files.first.id;
    if (videos.length == 1) return videos.first.id;

    final num targetNumber = episodeNumber ?? episodeIndex + 1;
    final List<TorrentFileStat> named = videos
        .where((TorrentFileStat file) => _matchesEpisode(file, targetNumber))
        .toList(growable: false);
    if (named.isNotEmpty) return named.first.id;

    if (episodeNumbersIn(videos).isNotEmpty) {
      throw FormatException(
        'Episode ${_format(targetNumber)} was not found in the torrent files.',
      );
    }

    if (episodeIndex >= 0 && episodeIndex < videos.length) return videos[episodeIndex].id;
    return videos.first.id;
  }
}
