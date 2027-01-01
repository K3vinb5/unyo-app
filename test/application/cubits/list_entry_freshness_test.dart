import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/application/cubits/list_entry_freshness.dart';

void main() {
  test('a read without writes stays fresh', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    final int token = freshness.beginRead();
    expect(freshness.isFresh(token), isTrue);
  });

  test('a read begun during a write is stale forever', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    freshness.beginWrite();
    final int token = freshness.beginRead();
    expect(freshness.isFresh(token), isFalse);
    freshness.endWrite();
    expect(freshness.isFresh(token), isFalse);
  });

  test('a write invalidates reads taken before it, including after end', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    final int token = freshness.beginRead();
    freshness.beginWrite();
    expect(freshness.isFresh(token), isFalse);
    freshness.endWrite();
    expect(freshness.isFresh(token), isFalse);
  });

  test('a read taken after a write ended is fresh', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    freshness.beginWrite();
    freshness.endWrite();
    final int token = freshness.beginRead();
    expect(freshness.isFresh(token), isTrue);
  });
}
