// External dependencies
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regression guard for WP #128.
///
/// The 2026-11 report of "9 of 81 files never run" was a reporter artifact: the
/// expanded reporter only prints a line while exactly one test is active, so a
/// parallel run's log is an incomplete ledger. Tests themselves always ran
/// (`--reporter json` shows every suite). The fix keeps the run serial so the
/// log is complete, and this guard keeps both halves honest:
///
/// - `dart_test.yaml` must pin the concurrency, otherwise a suite can vanish
///   from the printed output again;
/// - every Dart file under `test/` is a test file if and only if its name ends
///   in `_test.dart`: a test file without a `main()` never runs, and a helper
///   file with a `main()` would be picked up as a test suite.
void main() {
  final RegExp mainEntry = RegExp(
    r'^\s*(?:Future<void>\s+|void\s+)?main\s*\(',
    multiLine: true,
  );

  test('the serial reporter configuration is still in place', () {
    final String config = File('dart_test.yaml').readAsStringSync();
    expect(config, contains('concurrency: 1'));
  });

  test('every Dart file under test/ has main() iff its name ends in _test.dart', () {
    final List<File> files = Directory('test')
        .listSync(recursive: true)
        .whereType<File>()
        .where((File file) => file.path.endsWith('.dart'))
        .toList()
      ..sort((File a, File b) => a.path.compareTo(b.path));

    final List<String> missingMain = <String>[];
    final List<String> unexpectedMain = <String>[];
    for (final File file in files) {
      final bool hasMain = mainEntry.hasMatch(file.readAsStringSync());
      final bool isTest = file.path.endsWith('_test.dart');
      if (isTest && !hasMain) missingMain.add(file.path);
      if (!isTest && hasMain) unexpectedMain.add(file.path);
    }

    expect(
      missingMain,
      isEmpty,
      reason:
          'These *_test.dart files have no main() entry point and would never '
          'run: ${missingMain.join(', ')}',
    );
    expect(
      unexpectedMain,
      isEmpty,
      reason:
          'These helper files declare main() but are not named *_test.dart, so '
          'they are silently skipped (rename them *_test.dart or drop main): '
          '${unexpectedMain.join(', ')}',
    );
  });

  test('all supported main entry point forms are accepted', () {
    expect(mainEntry.hasMatch('void main() {}'), isTrue);
    expect(mainEntry.hasMatch('Future<void> main() async {}'), isTrue);
    expect(mainEntry.hasMatch('main() {}'), isTrue);
    expect(mainEntry.hasMatch('class Helper {}\n'), isFalse);
  });
}
