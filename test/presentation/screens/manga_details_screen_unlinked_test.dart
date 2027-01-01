// External dependencies
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/manga_details_cubit.dart';
import 'package:unyo/application/states/manga_details_state.dart';
import 'package:logger/logger.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/presentation/screens/manga_details_screen.dart';

import '../../support/localized_app.dart';

class MockMangaDetailsCubit extends Mock implements MangaDetailsCubit {}

MangaDetailsState unlinkedState() => MangaDetailsState(
      loggedUser: UserModel.empty(),
      selectedMediaList: MediaListModel.empty(),
      selectedManga: MangaModel.empty().copyWith(
        id: 105,
        title: const TitleModel(romaji: 'Manga', english: 'Manga', nativeTitle: '', userPreferred: 'Manga'),
      ),
      mediaListEntry: MediaListEntryModel.empty(),
      newMediaListEntry: MediaListEntryModel.empty(),
      characters: (false, []),
      recommendations: (false, []),
      banners: [],
      alternateImage: '',
      installedExtensions: {},
      userLoaded: true,
      selectedExtension: null,
      extensionMangaResults: [],
      extensionEpisodeResults: [],
      extensionVideoResults: [],
      mediaLinkUnresolved: true,
    );

void main() {
  testWidgets('shows the same unlinked notice as the anime details screen', (WidgetTester tester) async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    sl.registerSingleton<UserNotifier>(UserNotifier(), instanceName: config.loggedUserNotifier);
    final MockMangaDetailsCubit cubit = MockMangaDetailsCubit();
    when(() => cubit.state).thenReturn(unlinkedState());
    when(() => cubit.stream).thenAnswer((_) => const Stream<MangaDetailsState>.empty());
    when(() => cubit.close()).thenAnswer((_) async {});
    sl.registerSingleton<MangaDetailsCubit>(cubit);

    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(1920, 1080),
        child: localizedApp(home: const Scaffold(body: MangaDetailsScreen())),
      ),
    );
    await tester.pump();

    expect(find.text('No match found'), findsOneWidget);
  });
}
