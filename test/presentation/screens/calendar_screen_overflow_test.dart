import 'dart:async';

import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'package:unyo/application/cubits/calendar_cubit.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/presentation/screens/calendar_screen.dart';
import 'package:unyo/presentation/widgets/styled/catalogue_error_retry.dart';

import '../../support/localized_app.dart';

class MockAnimeRepository extends Mock implements AnimeRepository {}
class MockUserNotifier extends Mock implements UserNotifier {}
class MockAnimeNotifier extends Mock implements AnimeNotifier {}
class MockMediaListNotifier extends Mock implements MediaListNotifier {}
class MockLogger extends Mock implements Logger {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const User user = UserModel(
    id: '1',
    name: 'tester',
    settings: SettingsModel(userService: Service.mal, metadataService: Service.mal),
    avatarImage: '',
    bannerImage: '',
  );

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
  });

  for (final Size size in <Size>[const Size(1280, 720), const Size(800, 600)]) {
    testWidgets('a failed calendar error bar does not overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (WidgetTester tester) async {
      await sl.reset();
      sl.allowReassignment = true;
      sl.registerSingleton<Logger>(MockLogger());
      final MockAnimeRepository repository = MockAnimeRepository();
      final MockUserNotifier userNotifier = MockUserNotifier();
      final StreamController<User> users = StreamController<User>.broadcast();
      addTearDown(users.close);
      when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
      when(() => userNotifier.currentUser).thenReturn(user);
      sl.registerSingleton<UserNotifier>(userNotifier, instanceName: config.loggedUserNotifier);
      when(() => repository.getCalendarReleases(1, any())).thenThrow(
        const CalendarFetchException(<String, List<Anime>>{'Monday': <Anime>[]}, 'upstream down'),
      );
      final CalendarCubit cubit = CalendarCubit(
        repository,
        userNotifier,
        MockAnimeNotifier(),
        MockMediaListNotifier(),
      );
      users.add(user);
      await tester.runAsync(() => pumpEventQueue());
      expect(cubit.state.failed, isTrue);
      expect(cubit.state.animeCalendarReleases.containsKey('Monday'), isTrue);
      sl.registerSingleton<CalendarCubit>(cubit);

      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(1280, 720),
          minTextAdapt: true,
          splitScreenMode: true,
          child: localizedApp(home: const CalendarScreen()),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(CatalogueErrorRetry), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the error bar must not overflow the column at $size');

      await tester.pumpWidget(const SizedBox.shrink());
      await cubit.close();
    });
  }
}
