import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/core/services/torrent/torrent_file_selector.dart';
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';

/// Ids start at 1, in the order of [paths].
List<TorrentFileStat> files(List<String> paths, {List<int>? lengths}) => <TorrentFileStat>[
      for (int i = 0; i < paths.length; i++)
        TorrentFileStat(id: i + 1, length: lengths?[i] ?? 100, path: paths[i]),
    ];

List<String> named(int from, int to, String Function(String number) name) =>
    <String>[for (int i = from; i <= to; i++) name('$i'.padLeft(2, '0'))];

int pick(List<TorrentFileStat> list, num episode, {num? extension, int? index, int count = 99, bool single = false}) =>
    TorrentFileSelector.select(
      list,
      episodeIndex: index ?? episode.toInt() - 1,
      episodeCount: count,
      episodeNumber: episode,
      extensionNumber: extension,
      isSingleEpisode: single,
    );

void main() {
  test('takes the only video, whatever its name', () {
    expect(pick(files(<String>['a.nfo', 'Show - 07.mkv', 'a.ass']), 3), 2);
  });

  test('takes the first file without any video', () {
    expect(pick(files(<String>['a.iso', 'b.iso']), 2), 1);
  });

  test('reads the usual name forms', () {
    for (final String Function(String) name in <String Function(String)>[
      (String n) => '[SubsPlease] Show - $n (1080p) [ABCD1234].mkv',
      (String n) => 'Show/Show S01E$n 1080p x265 10bit.mkv',
      (String n) => 'Show.S01E${n}v2.720p.mkv',
      (String n) => 'Show 1x$n (2019).mkv',
      (String n) => 'Show_Ep_$n.mkv',
      (String n) => 'Show Episode $n.mkv',
      (String n) => '$n. Title.mkv',
      (String n) => 'Show - $n [FLAC 2.0].mkv',
      (String n) => 'Show - $n DDP5.1 (2021).mkv',
      (String n) => 'Show.$n.1080p.WEB.mkv',
      (String n) => 'Show.S01E$n.100.Days.1080p.mkv',
    ]) {
      final List<TorrentFileStat> list = files(named(1, 12, name));
      for (final int episode in <int>[1, 2, 4, 5, 12]) {
        expect(pick(list, episode), episode, reason: name('$episode'));
      }
    }
  });

  test('ignores a number that belongs to the title', () {
    final List<TorrentFileStat> list = files(named(1, 12, (String n) => 'Kaiju No 8 - $n.mkv'));
    expect(pick(list, 5), 5);
    expect(pick(list, 8, count: 12), 8);
  });

  test('uses the episode number, not the place in the list', () {
    final List<TorrentFileStat> list = files(named(1, 4, (String n) => 'Show - $n.mkv'));
    expect(pick(list, 4, index: 2, count: 3), 4);
    expect(pick(list, 4, index: 4, count: 5), 4);
  });

  test('finds later seasons by either number', () {
    expect(pick(files(named(13, 24, (String n) => 'Show - $n.mkv')), 1, extension: 13), 1);
    expect(pick(files(named(1, 24, (String n) => 'Show - $n.mkv')), 1, extension: 13), 13);
    expect(pick(files(named(1, 12, (String n) => 'Show S02E$n.mkv')), 2, extension: 14), 2);
  });

  test('a list with only the newest episode still goes by the name', () {
    expect(pick(files(named(1, 12, (String n) => 'Show - $n.mkv')), 5, index: 0, count: 1), 5);
  });

  test('openings, specials and menus do not hide the episodes', () {
    final List<TorrentFileStat> list = files(<String>[
      ...named(1, 12, (String n) => 'Kaiju No 8 - $n.mkv'),
      'Kaiju No 8 - NCOP 01.mkv', 'Kaiju No 8 - NCED1.mkv', 'Kaiju No 8 OVA - 01.mkv', 'Kaiju No 8 S00E02.mkv', 'Menu.mkv',
    ]);
    for (final int episode in <int>[1, 2, 8, 12]) {
      expect(pick(list, episode), episode);
    }
    expect(pick(files(named(1, 3, (String n) => 'Show OVA - $n.mkv')), 2), 2);
  });

  test('a number in an episode title is not its number', () {
    final List<TorrentFileStat> list = files(<String>['Show - 05 - 12 Angry Men.mkv', 'Show - 06 - Rain.mkv']);
    expect(pick(list, 5), 1);
    expect(() => pick(list, 12), throwsFormatException);
    expect(pick(files(<String>['Show - 04 - Rain.mkv', 'Show - 05 - A Special Day.mkv']), 5), 2);
  });

  test('a double episode is found by either number', () {
    final List<TorrentFileStat> list = files(<String>['Show S01E01-E02.mkv', 'Show S01E03.mkv']);
    expect(<int>[pick(list, 1), pick(list, 2), pick(list, 3)], <int>[1, 1, 2]);
  });

  test('a movie plays its largest video', () {
    final List<TorrentFileStat> list =
        files(<String>['Trailer.mkv', 'Movie (2016) [1080p].mkv'], lengths: <int>[5, 900]);
    expect(pick(list, 1, count: 1, single: true), 2);
  });

  test('uses the place only for unnumbered files of an equally long list', () {
    final List<TorrentFileStat> list = files(<String>['Pilot.mkv', 'Finale.mkv']);
    expect(pick(list, 2, count: 2), 2);
    expect(() => pick(list, 2, count: 12), throwsFormatException);
  });

  test('fails instead of playing another episode', () {
    final List<TorrentFileStat> batch = files(named(1, 3, (String n) => 'Show - $n.mkv'));
    expect(() => pick(batch, 9), throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('9'))));
    // Two seasons, both with an episode 1.
    final List<TorrentFileStat> seasons = files(<String>['Show S01E01.mkv', 'Show S01E02.mkv', 'Show S02E01.mkv']);
    expect(() => pick(seasons, 1), throwsFormatException);
    expect(pick(seasons, 2), 2);
  });
}
