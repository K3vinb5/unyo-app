import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/core/services/api/mal/mal_metadata_vocabularies.dart';

/// WP #166 review: MAL numbers some genres differently in the anime and manga
/// spaces, so the two tables must be separate and come from the live
/// `/v4/genres/anime` and `/v4/genres/manga` dictionaries (Tenrai/Jikan).
void main() {
  group('MalMetadataVocabularies genre tables', () {
    test('anime ids match /genres/anime, including the refreshed names', () {
      expect(MalMetadataVocabularies.animeGenreIdsByName['Action'], 1);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Avant Garde'], 5);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Mythology'], 6);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Strategy Game'], 11);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Hentai'], 12);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Girls Love'], 26);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Boys Love'], 28);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Suspense'], 41);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Seinen'], 42);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Josei'], 43);
      expect(MalMetadataVocabularies.animeGenreIdsByName['Crossdressing'], 81);
      expect(MalMetadataVocabularies.animeGenreIdsByName, hasLength(78));
    });

    test(
      'manga ids match /genres/manga and differ where MAL numbers differently',
      () {
        expect(MalMetadataVocabularies.mangaGenreIdsByName['Seinen'], 41);
        expect(MalMetadataVocabularies.mangaGenreIdsByName['Josei'], 42);
        expect(
          MalMetadataVocabularies.mangaGenreIdsByName['Crossdressing'],
          44,
        );
        expect(MalMetadataVocabularies.mangaGenreIdsByName['Suspense'], 45);
        expect(MalMetadataVocabularies.mangaGenreIdsByName['Memoir'], 68);
        expect(
          MalMetadataVocabularies.mangaGenreIdsByName['Urban Fantasy'],
          83,
        );
        expect(MalMetadataVocabularies.mangaGenreIdsByName, hasLength(79));
      },
    );

    test(
      'genreIdsFor uses the anime or manga table, never one shared table',
      () {
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>['Seinen'], manga: false),
          '42',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>['Seinen'], manga: true),
          '41',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>['Josei'], manga: false),
          '43',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>['Josei'], manga: true),
          '42',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>[
            'Suspense',
          ], manga: false),
          '41',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>[
            'Suspense',
          ], manga: true),
          '45',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>[
            'Action',
            'Seinen',
          ], manga: false),
          '1,42',
        );
        expect(
          MalMetadataVocabularies.genreIdsFor(<String>[
            'Action',
            'Seinen',
          ], manga: true),
          '1,41',
        );
      },
    );
  });

  group('MalMetadataVocabularies.orderFor', () {
    test(
      'Popularity sorts by members descending, never by the popularity rank',
      () {
        expect(MalMetadataVocabularies.orderFor('Popularity_Desc'), (
          orderBy: 'members',
          direction: 'desc',
        ));
        expect(MalMetadataVocabularies.orderFor('POPULARITY_ASC'), (
          orderBy: 'members',
          direction: 'desc',
        ));
      },
    );

    test('other sorts keep their column and direction', () {
      expect(MalMetadataVocabularies.orderFor('Score_Desc'), (
        orderBy: 'score',
        direction: 'desc',
      ));
      expect(MalMetadataVocabularies.orderFor('Members_Asc'), (
        orderBy: 'members',
        direction: 'asc',
      ));
      expect(MalMetadataVocabularies.orderFor('Unknown_Desc'), isNull);
    });
  });
}
