import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/core/services/torrent/torrent_file_selector.dart';
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';

/// Ids start at 1, like TorrServer numbers the files of a torrent.
List<TorrentFileStat> _files(List<String> paths) => <TorrentFileStat>[
      for (int i = 0; i < paths.length; i++) TorrentFileStat(id: i + 1, length: 1, path: paths[i]),
    ];

void main() {
  test('takes the only video, whatever the episode is', () {
    expect(TorrentFileSelector.select(_files(['[SubsPlease] Show - 1133 (1080p) [ABCDEF12].mkv']), 0), 1);
    expect(TorrentFileSelector.select(_files(['Show/info.nfo', 'Show/ep.mkv', 'Show/subs.ass']), 7), 2);
  });

  test('takes the file that carries the episode number', () {
    final List<TorrentFileStat> batch = _files([
      'Show/[Group] Show - 00 (1080p) [0123ABCD].mkv',
      'Show/[Group] Show - 01 (1080p) [0223ABCD].mkv',
      'Show/[Group] Show - 02v2 (1080p x265 10bit) [0323ABCD].mkv',
      'Show/[Group] Show - 12 (1080p) [0423ABCD].mkv',
    ]);
    expect(TorrentFileSelector.select(batch, 0), 2);
    expect(TorrentFileSelector.select(batch, 1), 3);
    expect(TorrentFileSelector.select(batch, 11), 4);
  });

  test('reads season and episode names', () {
    final List<TorrentFileStat> batch = _files([
      'Show.S02E01.1080p.WEB.H.264.mkv',
      'Show.S02E02.1080p.WEB.H.264.mkv',
      'Show.S02E10.1080p.WEB.H.264.mkv',
    ]);
    expect(TorrentFileSelector.select(batch, 1), 2);
    expect(TorrentFileSelector.select(batch, 9), 3);
  });

  test('uses the real episode number separately from the list position', () {
    final List<TorrentFileStat> batch = _files([
      'Show/Show - 01.mkv',
      'Show/Show - 02.mkv',
      'Show/Show - 03.mkv',
      'Show/Show - 04.mkv',
    ]);
    expect(TorrentFileSelector.select(batch, 4, episodeNumber: 4), 4);
    expect(TorrentFileSelector.select(batch, 2, episodeNumber: 4), 4);

    final List<TorrentFileStat> gappy = _files([
      'Show/Show - 01.mkv',
      'Show/Show - 02.mkv',
      'Show/Show - 04.mkv',
    ]);
    expect(TorrentFileSelector.select(gappy, 2, episodeNumber: 4), 3);
  });

  test('fails readably when names carry numbers but none matches the episode', () {
    final List<TorrentFileStat> batch = _files([
      'Show/Show - 01.mkv',
      'Show/Show - 02.mkv',
    ]);
    expect(
      () => TorrentFileSelector.select(batch, 0, episodeNumber: 4),
      throwsA(
        predicate(
          (Object error) =>
              error.toString().contains('Episode 4') && error.toString().contains('not found'),
        ),
      ),
    );
  });

  test('falls back to the position among the videos, then to the first', () {
    final List<TorrentFileStat> files = _files(['notes.txt', 'alpha.mkv', 'beta.mkv']);
    expect(TorrentFileSelector.select(files, 1), 3);
    expect(TorrentFileSelector.select(files, 9), 2);
  });

  test('falls back to the first file without any video', () {
    expect(TorrentFileSelector.select(_files(['a.bin', 'b.bin']), 1), 1);
  });
}
