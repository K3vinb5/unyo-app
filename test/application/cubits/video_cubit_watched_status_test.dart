// External dependencies
import 'package:flutter_test/flutter_test.dart';

// Internal dependencies
import 'package:unyo/application/cubits/video_cubit.dart';

void main() {
  group('VideoCubit.statusAfterWatchingEpisode', () {
    test('keeps REPEATING when the player marks an episode watched', () {
      expect(VideoCubit.statusAfterWatchingEpisode('Repeating'), 'Repeating');
      expect(VideoCubit.statusAfterWatchingEpisode('REPEATING'), 'Repeating');
    });

    test('turns every other status into Current', () {
      expect(VideoCubit.statusAfterWatchingEpisode('CURRENT'), 'Current');
      expect(VideoCubit.statusAfterWatchingEpisode('Planning'), 'Current');
      expect(VideoCubit.statusAfterWatchingEpisode('ADD TO LIST'), 'Current');
      expect(VideoCubit.statusAfterWatchingEpisode(''), 'Current');
    });
  });
}
