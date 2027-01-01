import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/domain/utils/episode_numbering.dart';

List<double> range(int from, int to) => <double>[for (int i = from; i <= to; i++) i.toDouble()];

void main() {
  test('a list without numbers counts by position', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[-1, -1, 0]);
    expect(numbering.numberAt(1), 2);
    expect(numbering.indexOf(3), 2);
    expect(numbering.indexOf(4), -1);
    expect(numbering.progressAt(2), 3);
    expect(numbering.extensionNumberAt(1), isNull);
  });

  test('a single unnumbered or extra-numbered movie is episode 1', () {
    for (final double number in <double>[-1, 0, 1, 7]) {
      final EpisodeNumbering numbering = EpisodeNumbering(<double>[number], total: 1);
      expect(numbering.indexOf(1), 0, reason: '$number');
      expect(numbering.progressAt(0), 1, reason: '$number');
    }
  });

  test('a list above the total continues earlier seasons', () {
    final EpisodeNumbering numbering = EpisodeNumbering(range(13, 24), total: 12);
    expect(numbering.indexOf(2), 1);
    expect(numbering.numberAt(1), 2);
    expect(numbering.extensionNumberAt(1), 14);
    expect(numbering.progressAt(1), 2);
    expect(numbering.indexOf(14), -1);
    expect(numbering.wholeNumbers, <int>[for (int i = 1; i <= 12; i++) i]);
  });

  test('a fractional recap does not move a later season', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[12.5, 13, 14], total: 12);
    expect(numbering.numberAt(1), 1);
    expect(numbering.indexOf(2), 2);
    expect(numbering.progressAt(0), isNull);
    expect(numbering.wholeNumbers, <int>[1, 2]);
  });

  test('a list within the total keeps its numbers', () {
    final EpisodeNumbering numbering = EpisodeNumbering(range(13, 24), total: 24);
    expect(numbering.indexOf(3), -1);
    expect(numbering.indexOf(14), 1);
    expect(numbering.numberAt(1), 14);
    expect(numbering.progressAt(1), 14);
  });

  test('without a total a list starting above 1 opens but records nothing', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[13, 14]);
    expect(numbering.indexOf(13), 0);
    expect(numbering.numberAt(0), 13);
    expect(numbering.progressAt(0), isNull);
    expect(EpisodeNumbering(range(1, 1150)).progressAt(1149), 1150);
    expect(EpisodeNumbering(<double>[9], total: 12).progressAt(0), 9);
  });

  test('extras, fractions and numbers past the total are not progress', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[0, 1, 1.5, 2, 3], total: 2);
    expect(<int?>[for (int i = 0; i < 5; i++) numbering.progressAt(i)], <int?>[null, 1, null, 2, null]);
    expect(numbering.numberAt(0), 0);
    expect(numbering.numberAt(-1), 0);
    expect(numbering.indexOf(0), -1);
  });

  test('12 never opens 12.5, in any order', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[13, 12.5, 12, 11, 1], total: 24);
    expect(numbering.indexOf(12), 2);
    expect(numbering.indexOf(12.5), 1);
  });

  test('next and previous skip dubs and prefer the same group', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[1, 1, 2, 2, 4], total: 12);
    expect(numbering.adjacentTo(0), 2);
    expect(numbering.adjacentTo(1, sameGroup: (int i) => i.isOdd), 3);
    expect(numbering.adjacentTo(3), 4);
    expect(numbering.adjacentTo(4), isNull);
    expect(numbering.adjacentTo(4, forward: false, sameGroup: (int i) => i == 3), 3);
    expect(numbering.adjacentTo(0, forward: false), isNull);
  });

  test('next and previous work on a newest-first list and leave extras', () {
    final EpisodeNumbering numbering = EpisodeNumbering(<double>[3, 2, 1, 0], total: 12);
    expect(numbering.adjacentTo(2), 1);
    expect(numbering.adjacentTo(2, forward: false), isNull);
    expect(numbering.adjacentTo(3), 2);
    expect(numbering.adjacentTo(3, forward: false), isNull);
  });

  test('the empty numbering knows nothing', () {
    expect(EpisodeNumbering.empty.numberAt(0), 0);
    expect(EpisodeNumbering.empty.indexOf(1), -1);
    expect(EpisodeNumbering.empty.progressAt(0), isNull);
  });
}
