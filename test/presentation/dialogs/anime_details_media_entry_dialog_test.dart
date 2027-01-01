// External dependencies
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/states/anime_details_state.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/presentation/dialogs/anime_details_media_entry_dialog.dart';
import 'package:unyo/domain/utils/episode_list.dart';

import '../../support/localized_app.dart';

class MockAnimeDetailsCubit extends Mock implements AnimeDetailsCubit {}

AnimeDetailsState stateFor(User user) => AnimeDetailsState(
      loggedUser: user,
      selectedMediaList: MediaListModel.empty(),
      selectedAnime: AnimeModel.empty(),
      mediaListEntry: MediaListEntryModel.empty(),
      newMediaListEntry: MediaListEntryModel.empty(),
      characters: (false, []),
      recommendations: (false, []),
      episodesInfo: [],
      episodesLoaded: false,
      banners: [],
      alternateImage: '',
      installedExtensions: {},
      userLoaded: true,
      animeServerDialogReady: false,
      animeServerDialogLoading: false,
      selectedExtension: null,
      extensionAnimeResults: [],
      selectedAnimeResultIndex: 0,
      extensionEpisodeResults: EpisodeList.empty,
      extensionVideoResults: [],
    );

ShikimoriUserModel shikimoriUser() => const ShikimoriUserModel(
      id: '23456789',
      name: 'shiki',
      settings: SettingsModel(userService: Service.shikimori),
      avatarImage: '',
      bannerImage: '',
      accessToken: '',
      refreshToken: '',
      accessTokenExpiresAt: '',
      profileUrl: '',
    );

MalUserModel malUser() => MalUserModel(
      id: '56789',
      name: 'tester',
      settings: SettingsModel.empty().copyWith(userService: Service.mal),
      avatarImage: '',
      bannerImage: '',
      accessToken: 'access',
      refreshToken: 'refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
      profileUrl: '',
    );

AnilistUserModel anilistUser() => const AnilistUserModel(
      id: '1',
      name: 'ani',
      settings: SettingsModel(),
      avatarImage: '',
      bannerImage: '',
      accessCode: '',
      accessToken: '',
      refreshToken: '',
    );

Future<void> pumpDialog(WidgetTester tester, AnimeDetailsState state) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final MockAnimeDetailsCubit cubit = MockAnimeDetailsCubit();
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => const Stream<AnimeDetailsState>.empty());
  await tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(1920, 1080),
      child: localizedApp(
        home: Scaffold(
          body: AnimeDetailsMediaEntryDialog(cubit: cubit),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('the date controls are hidden for a MyAnimeList account', (WidgetTester tester) async {
    await pumpDialog(tester, stateFor(malUser()));

    expect(find.text('Started At:'), findsNothing);
    expect(find.text('Completed At:'), findsNothing);
  });

  testWidgets('the date controls are hidden for a Shikimori account', (WidgetTester tester) async {
    await pumpDialog(tester, stateFor(shikimoriUser()));

    expect(find.text('Started At:'), findsNothing);
    expect(find.text('Completed At:'), findsNothing);
  });

  testWidgets('the date controls stay visible for an AniList account', (WidgetTester tester) async {
    await pumpDialog(tester, stateFor(anilistUser()));

    expect(find.text('Started At:'), findsOneWidget);
    expect(find.text('Completed At:'), findsOneWidget);
  });
}
