import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'package:unyo/application/cubits/calendar_cubit.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockLogger extends Mock implements Logger {}

void main() {
  late CalendarCubit cubit;
  late MockAnimeRepository repository;
  late MockUserNotifier userNotifier;
  late StreamController<User> users;

  final User user = const UserModel(
    id: '1',
    name: 'tester',
    settings: SettingsModel(
      userService: Service.mal,
      metadataService: Service.mal,
    ),
    avatarImage: '',
    bannerImage: '',
  );

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    repository = MockAnimeRepository();
    userNotifier = MockUserNotifier();
    users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
    cubit = CalendarCubit(
      repository,
      userNotifier,
      MockAnimeNotifier(),
      MockMediaListNotifier(),
    );
  });

  tearDown(() async {
    await cubit.close();
  });

  test(
    'a partly loaded calendar keeps its days and exposes the failure with retry',
    () async {
      final List<Anime> monday = <Anime>[AnimeModel.empty().copyWith(id: 1)];
      when(() => repository.getCalendarReleases(1, any())).thenThrow(
        CalendarFetchException(<String, List<Anime>>{
          'Monday': monday,
        }, 'upstream down'),
      );

      users.add(user);
      await pumpEventQueue();

      expect(cubit.state.isLoading, isFalse);
      expect(cubit.state.failed, isTrue);
      expect(
        cubit.state.animeCalendarReleases['Monday']!.single.id,
        1,
        reason: 'days fetched before the failure are kept',
      );

      when(() => repository.getCalendarReleases(1, any())).thenAnswer(
        (_) async => <String, List<Anime>>{
          'Monday': monday,
          'Tuesday': <Anime>[AnimeModel.empty().copyWith(id: 2)],
        },
      );
      await cubit.retry();

      expect(cubit.state.failed, isFalse);
      expect(cubit.state.animeCalendarReleases.keys, <String>[
        'Monday',
        'Tuesday',
      ]);
    },
  );
}
