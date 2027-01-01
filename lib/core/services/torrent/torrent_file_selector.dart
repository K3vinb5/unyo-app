import 'package:path/path.dart' as path;
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';

/// Picks the file of a torrent that holds the requested episode.
class TorrentFileSelector {
  static const Set<String> _videoExtensions = <String>{
    '.mkv', '.mp4', '.avi', '.webm', '.mov', '.m4v', '.ts', '.m2ts', '.wmv', '.flv', '.mpg', '.mpeg', '.ogm',
  };

  /// Numbers in release names that are never an episode: CRCs, resolutions,
  /// codecs, bit depths, audio channels and years.
  static final RegExp _noise = RegExp(
    r'\[[0-9a-f]{8}\]'
    r'|\b\d{3,4}x\d{3,4}\b'
    r'|\b\d{3,4}[pi]\b'
    r'|\b[xh][. ]?26[45]\b'
    r'|\b\d+-?bits?\b'
    r'|\b(?:flac|aac|ac3|e-?ac-?3|ddp?|dts|opus|truehd)[ ._-]?\d\.\d\b'
    r'|\b[257]\.[01]\b'
    r'|[(\[](?:19|20)\d\d[)\]]',
  );

  /// Forms that name an episode: S01E04, 1x04, E04, Ep 04, Episode 4.
  static final RegExp _explicit = RegExp(
    r'(?:\bs\d{1,2}[ ._-]*e|\b\d{1,2}x|\b(?:episode|ep|e)[ ._-]*)0*(\d+(?:\.\d(?!\d))?)(?:v\d+)?(?![0-9a-z])',
  );

  static final RegExp _bare = RegExp(r'(?<![0-9a-z.])0*(\d+(?:\.\d(?!\d))?)(?:v\d+)?(?![0-9a-z])');

  /// Openings, specials and menus that come with a batch and count on their own.
  static final RegExp _special = RegExp(
    r'\b(?:ova|oad|ona|nc[ ._-]?(?:op|ed)\d*|creditless|sp\d+|specials?|s00e\d+|menu|trailer|teaser|preview|pv\d*|extras?)\b',
  );

  static String _baseName(TorrentFileStat file) =>
      path.posix.basenameWithoutExtension(file.path).toLowerCase().replaceAll('_', ' ');

  static String _cleanName(TorrentFileStat file) {
    final String base = _baseName(file);
    final String name = base.replaceAll(_noise, ' ');
    // Scene names use dots for spaces.
    return base.contains(' ') ? name : name.replaceAll('.', ' ');
  }

  /// Whether the words before the last number name a special. What follows is
  /// the episode's own title ("05 - A Special Day").
  static bool _isSpecial(TorrentFileStat file) {
    final String name = _cleanName(file);
    final Iterable<RegExpMatch> numbers = RegExp(r'\d+').allMatches(name);
    return _special.hasMatch(numbers.isEmpty ? name : name.substring(0, numbers.last.end));
  }

  /// The episode numbers [file] may stand for, the most likely one first.
  /// Explicit forms can name several, as in S01E01-E02.
  static ({bool isExplicit, List<num> values}) _numbersIn(TorrentFileStat file) {
    final String name = _cleanName(file);
    final Iterable<RegExpMatch> explicit = _explicit.allMatches(name);
    return (
      isExplicit: explicit.isNotEmpty,
      values: (explicit.isNotEmpty ? explicit : _bare.allMatches(name))
          .map((RegExpMatch match) => num.parse(match.group(1)!))
          .where((num number) => number > 0)
          .toList(),
    );
  }

  /// Returns the id of the file for an episode. [files] must not be empty.
  ///
  /// [episodeIndex] is the entry's place in the extension's list and
  /// [episodeCount] the length of that list. [episodeNumber] is the title's
  /// number, [extensionNumber] the one the extension uses, which differs for
  /// later seasons and is what such files usually carry.
  ///
  /// A single video always plays, and a title known to have one episode
  /// ([isSingleEpisode]) plays its largest video. Otherwise the names decide. The place in the list only helps when
  /// the torrent has as many videos as the list has entries. Without a sure
  /// answer this throws a [FormatException] instead of playing another episode.
  static int select(
    List<TorrentFileStat> files, {
    required int episodeIndex,
    required int episodeCount,
    required num episodeNumber,
    num? extensionNumber,
    bool isSingleEpisode = false,
  }) {
    final List<TorrentFileStat> all = files
        .where((TorrentFileStat file) => _videoExtensions.contains(path.posix.extension(file.path).toLowerCase()))
        .toList(growable: false);
    if (all.isEmpty) return files.first.id;
    if (all.length == 1) return all.first.id;
    if (isSingleEpisode) {
      return all.reduce((TorrentFileStat a, TorrentFileStat b) => b.length > a.length ? b : a).id;
    }

    final List<TorrentFileStat> episodes =
        all.where((TorrentFileStat file) => !_isSpecial(file)).toList(growable: false);
    // An OVA series consists of nothing else.
    final List<TorrentFileStat> videos = episodes.isEmpty ? all : episodes;

    final List<({bool isExplicit, List<num> values})> parsed = <({bool isExplicit, List<num> values})>[
      for (final TorrentFileStat video in videos) _numbersIn(video),
    ];
    final List<List<num>> numbers = <List<num>>[for (final parse in parsed) parse.values];
    // A number in every name belongs to the title ("Kaiju No. 8"). Only one
    // occurrence goes, because episode 8 of that title carries it twice.
    final Set<num> shared = videos.length == 1
        ? <num>{}
        : numbers
            .map((List<num> list) => list.toSet())
            .reduce((Set<num> a, Set<num> b) => a.intersection(b));
    for (final List<num> list in numbers) {
      shared.forEach(list.remove);
    }

    final int? positioned =
        videos.length == episodeCount && episodeIndex >= 0 && episodeIndex < videos.length ? episodeIndex : null;
    for (final num wanted in <num>{?extensionNumber, if (episodeNumber > 0) episodeNumber}) {
      final List<int> matches = <int>[
        for (int i = 0; i < videos.length; i++)
          // Later numbers belong to the episode's title ("05 - 12 Angry Men").
          if (parsed[i].isExplicit ? numbers[i].contains(wanted) : numbers[i].firstOrNull == wanted) i,
      ];
      if (matches.length == 1) return videos[matches.single].id;
      if (matches.contains(positioned)) return videos[positioned!].id;
      if (matches.isNotEmpty) break;
    }
    if (positioned != null && numbers.every((List<num> list) => list.isEmpty)) return videos[positioned].id;
    throw FormatException('Episode $episodeNumber was not found in the torrent files.');
  }
}
