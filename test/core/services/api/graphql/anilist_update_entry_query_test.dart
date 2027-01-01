import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/core/services/api/graphql/queries/anilist_queries.dart';

void main() {
  // The reply of the save becomes the editor's stored entry. A missing date part
  // would be written back as null by the next save.
  test('the save mutation asks for every part of both dates', () {
    for (final String field in <String>['startedAt', 'completedAt']) {
      final Match? selection = RegExp('\\b$field \\{([^}]*)\\}').firstMatch(updateMediaEntryQuery);
      expect(selection, isNotNull, reason: field);
      expect(selection!.group(1)!.split(RegExp(r'\s+')).where((String s) => s.isNotEmpty), <String>['day', 'month', 'year'],
          reason: field);
    }
  });
}
