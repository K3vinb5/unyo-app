// External dependencies
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/services/api/dto/anizip/anizip_id_mappings_entity.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/media/media_id_service.dart';

/// AniZip leg of the MAL pivot.
class MediaMappingRepositoryAnizip implements AniZipIdLookup {
  final HttpService _httpService = sl<HttpService>();
  final Logger _logger = sl<Logger>();

  @override
  Future<int?> malIdForAnilistId(int anilistId) async {
    final AnizipIdMappingsMappings? mappings = await _mappings(
      'anilist_id=$anilistId',
      "AniList $anilistId",
    );
    final int malId = mappings?.malId ?? 0;
    if (malId <= 0) return null;
    return malId;
  }

  @override
  Future<int?> anilistIdForMalId(int malId) async {
    final AnizipIdMappingsMappings? mappings = await _mappings(
      'mal_id=$malId',
      "MAL $malId",
    );
    final int anilistId = mappings?.anilistId ?? 0;
    if (anilistId <= 0) return null;
    return anilistId;
  }

  /// One `/mappings` call; the payload carries both id directions, so the two
  /// public methods differ only in the query field and the field they read.
  Future<AnizipIdMappingsMappings?> _mappings(String query, String label) async {
    _logger.i("Resolving the AniZip mapping of $label");
    try {
      ApiResponse<AnizipIdMappingsEntity> response = await _httpService.get<AnizipIdMappingsEntity>(
        "${config.anizipBaseEndpoint}/mappings?$query",
        fromJson: AnizipIdMappingsEntity.fromJson,
      );
      if (response.statusCode == 429 || response.statusCode >= 500) {
        _logger.e("AniZip mapping lookup failed for $label: status ${response.statusCode}");
        throw HttpServerException(response.statusCode, 'AniZip mapping lookup failed');
      }
      if (response.statusCode > 299) {
        _logger.e("AniZip mapping lookup failed for $label: status ${response.statusCode}");
        return null;
      }
      return response.data.mappings;
    } on HttpServerException catch (e) {
      if (e.statusCode == 429 || e.statusCode >= 500) rethrow;
      _logger.w("AniZip mapping lookup missed for $label: ${e.statusCode}");
      return null;
    } on HttpException {
      rethrow;
    } on TimeoutException {
      throw HttpTimeoutException("AniZip mapping lookup for $label timed out");
    } on SocketException catch (e) {
      throw HttpNetworkException("AniZip mapping lookup for $label failed: ${e.message}");
    } on http.ClientException catch (e) {
      throw HttpNetworkException("AniZip mapping lookup for $label failed: ${e.message}");
    } catch (e) {
      // A malformed payload is a real "no match"; transport failures above are
      // surfaced so the caller can keep the entry unread and retry later.
      _logger.w("AniZip mapping lookup failed for $label: $e");
      return null;
    }
  }
}
