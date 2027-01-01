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

  /// Returns the id of the file for the episode at the 0-based [episodeIndex].
  ///
  /// Order: the only video file; the one video whose name carries the episode
  /// number; the video at that position; the first video. [files] must not be
  /// empty.
  static int select(List<TorrentFileStat> files, int episodeIndex) {
    final List<TorrentFileStat> videos = files
        .where((TorrentFileStat file) => _videoExtensions.contains(path.posix.extension(file.path).toLowerCase()))
        .toList(growable: false);
    if (videos.isEmpty) return files.first.id;
    if (videos.length == 1) return videos.first.id;

    final RegExp number = RegExp('(?:^|[^a-z0-9.])(?:e|ep|episode)?[ ._]*0*${episodeIndex + 1}(?:v\\d+)?(?![0-9a-z])');
    final List<TorrentFileStat> named = videos.where((TorrentFileStat file) {
      final String name = path.posix.basenameWithoutExtension(file.path).toLowerCase().replaceAll(_noise, ' ');
      return number.hasMatch(name);
    }).toList(growable: false);
    if (named.length == 1) return named.first.id;

    if (episodeIndex >= 0 && episodeIndex < videos.length) return videos[episodeIndex].id;
    return videos.first.id;
  }
}
