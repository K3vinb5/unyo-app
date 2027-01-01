// External dependencies
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the test-injection helper contract: adding a cubit must never mean
/// editing `test/support/test_deps.dart`, and every cubit must be reachable
/// through the production registration list.
void main() {
  test('the test helper carries no concrete cubit knowledge', () {
    final String source =
        File('test/support/test_deps.dart').readAsStringSync();

    expect(
      source.contains('application/cubits/'),
      isFalse,
      reason:
          'test_deps.dart must stay generic; construct cubits through '
          'registerApplicationCubits instead of listing them here',
    );
  });

  test('TestDeps registers a mock for every type the production locator registers', () {
    final String locator = File('lib/core/di/locator.dart').readAsStringSync();
    final String testDeps = File('test/support/test_deps.dart').readAsStringSync();

    final Set<String> locatorTypes = registrationTypesOf(locator);
    final Set<String> testTypes = registrationTypesOf(testDeps);
    // The cubit factories come from registerApplicationCubits, which TestDeps
    // calls at runtime instead of re-listing them.
    expect(
      testDeps,
      contains('registerApplicationCubits('),
      reason: 'TestDeps must build cubits through the production registration list',
    );
    testTypes.addAll(
      RegExp(r'registerFactory<\s*(\w+)\s*>')
          .allMatches(locator)
          .map((RegExpMatch match) => match.group(1)!),
    );

    final List<String> missing = locatorTypes.difference(testTypes).toList()..sort();
    expect(
      missing,
      isEmpty,
      reason:
          'TestDeps is missing mocks for types the locator registers: '
          '${missing.join(', ')}. Register one in _registerDefaults().',
    );
  });

  test('TestDeps registers every named instance the locator registers', () {
    final Set<String> locatorNames = namedInstancesOf(
      File('lib/core/di/locator.dart').readAsStringSync(),
    );
    final Set<String> testNames = namedInstancesOf(
      File('test/support/test_deps.dart').readAsStringSync(),
    );

    final List<String> missing = locatorNames.difference(testNames).toList()..sort();
    expect(
      missing,
      isEmpty,
      reason: 'TestDeps is missing named registrations: ${missing.join(', ')}',
    );
  });

  test('every cubit is registered by the production registration function', () {
    final String locator = File('lib/core/di/locator.dart').readAsStringSync();
    final List<File> cubitFiles = Directory('lib/application/cubits')
        .listSync()
        .whereType<File>()
        .where((File file) => file.path.endsWith('_cubit.dart'))
        .toList();

    expect(cubitFiles, isNotEmpty);
    for (final File file in cubitFiles) {
      expect(
        locator,
        contains('registerFactory<${CubitFileName.classNameOf(file)}>'),
        reason:
            '${CubitFileName.classNameOf(file)} must be constructible through '
            'registerApplicationCubits so tests get it for free',
      );
    }
  });
}

/// Maps `anime_details_cubit.dart` to its `AnimeDetailsCubit` class name.
class CubitFileName {
  static String classNameOf(File file) {
    final String base = file.path
        .split(Platform.pathSeparator)
        .last
        .replaceAll('_cubit.dart', '');
    final String pascal = base
        .split('_')
        .map((String part) => part[0].toUpperCase() + part.substring(1))
        .join();
    return '${pascal}Cubit';
  }
}
/// Every concrete type name passed to a `register*<T>` call in [source].
Set<String> registrationTypesOf(String source) {
  return RegExp(r'register\w*<\s*([A-Za-z0-9_]+)\s*>')
      .allMatches(source)
      .map((RegExpMatch match) => match.group(1)!)
      .toSet();
}

/// Every `instanceName: config.<name>` expression in [source].
Set<String> namedInstancesOf(String source) {
  return RegExp(r'instanceName:\s*config\.(\w+)')
      .allMatches(source)
      .map((RegExpMatch match) => match.group(1)!)
      .toSet();
}
