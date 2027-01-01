// External dependencies
import 'package:flutter_test/flutter_test.dart';

// Internal dependencies
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/video/skip_window.dart';

void main() {
  AniskipTimesResults window({double start = -1, double end = -1}) {
    final AniskipTimesResults result = AniskipTimesResults();
    result.interval.startTime = start;
    result.interval.endTime = end;
    return result;
  }

  group('activeSkipWindow', () {
    test('opening wins when the two windows overlap', () {
      expect(
        activeSkipWindow(
          position: const Duration(seconds: 50),
          opening: window(start: 40, end: 60),
          ending: window(start: 45, end: 70),
        ),
        SkipWindowKind.opening,
      );
    });

    test('a zero-length or negative window means no data', () {
      expect(
        activeSkipWindow(
          position: Duration.zero,
          opening: window(start: -1, end: -1),
          ending: window(start: 0, end: 0),
        ),
        SkipWindowKind.none,
      );
    });
  });
}
