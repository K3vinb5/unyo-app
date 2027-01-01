import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/application/cubits/list_entry_freshness.dart';

void main() {
  test('a read without writes stays fresh', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    final ListEntryReadToken token = freshness.beginRead(1);
    expect(freshness.isFresh(token), isTrue);
  });

  test('a read begun during a write is stale forever', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    freshness.beginWrite(1);
    final ListEntryReadToken token = freshness.beginRead(1);
    expect(freshness.isFresh(token), isFalse);
    freshness.endWrite(1);
    expect(freshness.isFresh(token), isFalse);
  });

  test('a write invalidates reads taken before it, including after end', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    final ListEntryReadToken token = freshness.beginRead(1);
    freshness.beginWrite(1);
    expect(freshness.isFresh(token), isFalse);
    freshness.endWrite(1);
    expect(freshness.isFresh(token), isFalse);
  });

  test('a read taken after a write ended is fresh', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    freshness.beginWrite(1);
    freshness.endWrite(1);
    final ListEntryReadToken token = freshness.beginRead(1);
    expect(freshness.isFresh(token), isTrue);
  });

  test('a write to one title leaves reads of another alone', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    final ListEntryReadToken before = freshness.beginRead(2);
    freshness.beginWrite(1);
    final ListEntryReadToken during = freshness.beginRead(2);
    expect(freshness.isFresh(before), isTrue);
    expect(freshness.isFresh(during), isTrue);
    freshness.endWrite(1);
    expect(freshness.isFresh(during), isTrue);
  });

  test('reads stay stale until the last of two overlapping writes ended', () {
    final ListEntryFreshness freshness = ListEntryFreshness();
    freshness.beginWrite(1);
    freshness.beginWrite(1);
    freshness.endWrite(1);
    expect(freshness.isFresh(freshness.beginRead(1)), isFalse);
    freshness.endWrite(1);
    expect(freshness.isFresh(freshness.beginRead(1)), isTrue);
  });
}
