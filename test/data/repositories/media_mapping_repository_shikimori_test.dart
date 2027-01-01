import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:retry/retry.dart';

import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/data/repositories/media_mapping_repository_shikimori.dart';

void main() {
  setUp(() async {
    await sl.reset();
    sl.allowReassignment = true;
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    sl.registerSingleton<ResponseCacheScope>(ResponseCacheScope());
  });

  MediaMappingRepositoryShikimori repositoryFor(
    Future<http.Response> Function(http.Request) handler,
  ) {
    final HttpService service = HttpService(
      client: MockClient(handler),
      retryOptions: const RetryOptions(maxAttempts: 1),
    );
    sl.registerSingleton<HttpService>(service);
    sl.registerSingleton<GraphQLService>(
      GraphQLService(httpService: service, endpoint: config.shikimoriGraphQLEndpoint),
      instanceName: config.shikimoriGraphQlService,
    );
    return MediaMappingRepositoryShikimori();
  }

  test('a timeout is surfaced instead of looking like no candidates', () async {
    final MediaMappingRepositoryShikimori repo =
        repositoryFor((_) async => throw TimeoutException('slow'));

    await expectLater(
      repo.searchCandidates(Service.shikimori, 'Kusuriya'),
      throwsA(isA<HttpTimeoutException>()),
    );
  });

  test('5xx and 429 are surfaced; 404 and GraphQL errors stay a miss', () async {
    await expectLater(
      repositoryFor((_) async => http.Response('down', 503))
          .searchCandidates(Service.shikimori, 'Kusuriya'),
      throwsA(isA<HttpServerException>()),
    );
    await expectLater(
      repositoryFor((_) async => http.Response('limited', 429))
          .lookupByMalId(Service.shikimori, 58514),
      throwsA(isA<HttpServerException>()),
    );
    expect(
      await repositoryFor((_) async => http.Response('gone', 404))
          .searchCandidates(Service.shikimori, 'Kusuriya'),
      isEmpty,
    );
    expect(
      await repositoryFor(
        (_) async => http.Response(
          jsonEncode(<String, dynamic>{
            'errors': <Map<String, dynamic>>[
              <String, dynamic>{'message': 'no match'},
            ],
          }),
          200,
        ),
      ).searchCandidates(Service.shikimori, 'Kusuriya'),
      isEmpty,
    );
  });
}
