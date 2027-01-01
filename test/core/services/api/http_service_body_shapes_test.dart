// External dependencies
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';

void main() {
  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    sl.registerSingleton<ResponseCacheScope>(ResponseCacheScope());
  });

  HttpService serviceReturning(String body, {int statusCode = 200}) {
    final http.Client client = MockClient((http.Request request) async {
      return http.Response(
        body,
        statusCode,
        headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
      );
    });
    return HttpService(client: client);
  }

  Map<String, dynamic> identity(Map<String, dynamic> json) => json;

  test('a JSON list body is wrapped as list', () async {
    final HttpService service = serviceReturning('[{"name":"One"}]');

    final ApiResponse<Map<String, dynamic>> response = await service.get<Map<String, dynamic>>(
      'https://example.test/list',
      fromJson: identity,
    );

    expect(response.data['list'], <dynamic>[
      <String, dynamic>{'name': 'One'},
    ]);
  });

  test('a JSON object body reaches fromJson unchanged', () async {
    final HttpService service = serviceReturning('{"name":"One"}');

    final ApiResponse<Map<String, dynamic>> response = await service.get<Map<String, dynamic>>(
      'https://example.test/object',
      fromJson: identity,
    );

    expect(response.data, <String, dynamic>{'name': 'One'});
  });

  test('an empty body reaches fromJson as an empty map', () async {
    final HttpService service = serviceReturning('');

    final ApiResponse<Map<String, dynamic>> response = await service.get<Map<String, dynamic>>(
      'https://example.test/empty',
      fromJson: identity,
    );

    expect(response.data, isEmpty);
  });

  test('a scalar JSON body is rejected', () async {
    final HttpService service = serviceReturning('42');

    await expectLater(
      service.get<Map<String, dynamic>>(
        'https://example.test/scalar',
        fromJson: identity,
        ignoreCache: true,
      ),
      throwsFormatException,
    );
  });

  test('an invalid JSON body is rejected', () async {
    final HttpService service = serviceReturning('<html>Sign In</html>');

    await expectLater(
      service.get<Map<String, dynamic>>(
        'https://example.test/invalid',
        fromJson: identity,
        ignoreCache: true,
      ),
      throwsFormatException,
    );
  });
}
