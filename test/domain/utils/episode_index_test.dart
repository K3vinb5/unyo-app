// External dependencies
import 'package:flutter_test/flutter_test.dart';
import 'package:jni/jni.dart' show JString;
import 'package:mocktail/mocktail.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';
// Internal dependencies
import 'package:unyo/domain/utils/episode_index.dart';

class MockJSEpisode extends Mock implements JSEpisode {}
class MockJString extends Mock implements JString {}

JSEpisode _episodeWithNumber(num number, {String? scanlator}) {
  final JSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number.toDouble());
  if (scanlator == null) {
    when(() => episode.getScanlator()).thenReturn(null);
  } else {
    final MockJString jString = MockJString();
    when(() => jString.toDartString()).thenReturn(scanlator);
    when(() => episode.getScanlator()).thenReturn(jString);
  }
  return episode;
}

void main() {
  group('resolveEpisodeIndexFromNumbers', () {
    test('returns the position of the exact episode number when index != number', () {
      // List starts at 1 but skips 4, so episode 5 lives at index 3 (not 4).
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([1, 2, 3, 5, 6], 5), 3);
    });

    test('does not play another episode when a list numbered from 1 lacks the number', () {
      // A preview numbered 0 and episode 1: episode 2 must not open episode 1.
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([0, 1], 2), -1);
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([1, 2, 4], 3), -1);
    });

    test('falls back to the position only when the list sets no numbers', () {
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([-1, -1, -1], 3), 2);
      expect(
        EpisodeIndex.resolveEpisodeIndexFromNumbers([13, 14, 15], 3),
        -1,
        reason: 'without a known count the real numbers are authoritative, so missing episode 3 is missing',
      );
    });

    test('uses the real numbers when the list starts mid-series but the count covers them', () {
      final List<int> numbers = List<int>.generate(12, (int i) => 13 + i);
      for (final int? knownCount in <int?>[24, null]) {
        expect(EpisodeIndex.resolveEpisodeIndexFromNumbers(numbers, 3, knownEpisodeCount: knownCount), -1);
        expect(EpisodeIndex.resolveEpisodeIndexFromNumbers(numbers, 14, knownEpisodeCount: knownCount), 1);
        expect(EpisodeIndex.episodeNumberAt(numbers, 1, knownEpisodeCount: knownCount), 14);
      }
    });

    test('converts a continuation-season number when every number is past the title count', () {
      final List<int> numbers = List<int>.generate(12, (int i) => 13 + i);
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers(numbers, 2, knownEpisodeCount: 12), 1);
      expect(EpisodeIndex.episodeNumberAt(numbers, 1, knownEpisodeCount: 12), 2);
    });

    test('does not truncate fractional episode numbers', () {
      // Newest-first list; 12 must open 12 and 12.5 must open 12.5.
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([12.5, 12], 12), 1);
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([12.5, 12], 12.5), 0);
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([12, 12.5], 12), 0);
      expect(EpisodeIndex.episodeNumberAt([12, 12.5], 0), 12);
      expect(EpisodeIndex.episodeNumberAt([12, 12.5], 1), 12.5);
    });

    test('returns -1 when the episode is out of range', () {
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([1, 2, 3], 9), -1);
      expect(EpisodeIndex.resolveEpisodeIndexFromNumbers([], 1), -1);
    });
  });

  group('episodeNumberAt', () {
    test('uses the number of a list that starts at episode 1', () {
      expect(EpisodeIndex.episodeNumberAt([0, 1, 2], 1), 1);
      expect(EpisodeIndex.episodeNumberAt([0, 1, 2], 0), 0);
      expect(EpisodeIndex.episodeNumberAt([1, 2, 4], 2), 4);
    });

    test('uses the real number otherwise', () {
      expect(EpisodeIndex.episodeNumberAt([13, 14, 15], 1), 14);
      expect(EpisodeIndex.episodeNumberAt([13, 14, 15], 1, knownEpisodeCount: 12), 2);
      expect(EpisodeIndex.episodeNumberAt([-1, -1], 1), 2);
      expect(EpisodeIndex.episodeNumberAt([], 3), 4);
    });
  });

  group('adjacentEpisodeIndex', () {
    test('skips another dub of the same number and prefers the same scanlator', () {
      final List<JSEpisode> episodes = [
        _episodeWithNumber(1, scanlator: 'SubA'),
        _episodeWithNumber(1, scanlator: 'SubB'),
        _episodeWithNumber(2, scanlator: 'SubA'),
        _episodeWithNumber(2, scanlator: 'SubB'),
      ];
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 0), 2);
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 1), 3);
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 2, forward: false), 0);
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 3, forward: false), 1);
    });

    test('falls back to the next distinct number when the scanlator is absent', () {
      final List<JSEpisode> episodes = [
        _episodeWithNumber(1, scanlator: 'SubA'),
        _episodeWithNumber(1, scanlator: 'SubB'),
        _episodeWithNumber(2, scanlator: 'SubB'),
      ];
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 0), 2);
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 1), 2);
    });

    test('a movie or a single-number list has no next or previous', () {
      expect(EpisodeIndex.adjacentEpisodeIndex([_episodeWithNumber(1)], 0), isNull);
      expect(
        EpisodeIndex.adjacentEpisodeIndex(
          [_episodeWithNumber(1, scanlator: 'A'), _episodeWithNumber(1, scanlator: 'B')],
          0,
        ),
        isNull,
      );
    });

    test('uses positions for a list without numbers', () {
      final List<JSEpisode> episodes = [
        _episodeWithNumber(-1),
        _episodeWithNumber(-1),
        _episodeWithNumber(-1),
      ];
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 0), 1);
      expect(EpisodeIndex.adjacentEpisodeIndex(episodes, 2, forward: false), 1);
    });
  });

  group('resolveExtensionEpisodeIndex', () {
    test('resolves the episode number against the extension episode list', () {
      final List<JSEpisode> episodes = [
        _episodeWithNumber(1),
        _episodeWithNumber(2),
        _episodeWithNumber(3),
        _episodeWithNumber(5),
        _episodeWithNumber(6),
      ];

      expect(EpisodeIndex.resolveExtensionEpisodeIndex(episodes, 5), 3);
      expect(EpisodeIndex.resolveExtensionEpisodeIndex(episodes, 6), 4);
    });

    test('falls back to the position when the extension sets no numbers', () {
      final List<JSEpisode> episodes = [
        _episodeWithNumber(-1),
        _episodeWithNumber(-1),
        _episodeWithNumber(-1),
      ];

      expect(EpisodeIndex.resolveExtensionEpisodeIndex(episodes, 3), 2);
    });

    test('returns -1 when the episode is not part of the extension list', () {
      final List<JSEpisode> episodes = [_episodeWithNumber(1), _episodeWithNumber(2)];

      expect(EpisodeIndex.resolveExtensionEpisodeIndex(episodes, 7), -1);
    });
  });
}
