// External dependencies
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Internal dependencies
import 'package:unyo/application/cubits/anime_advanced_search_cubit.dart';
import 'package:unyo/application/cubits/anime_cubit.dart';
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/cubits/calendar_cubit.dart';
import 'package:unyo/application/cubits/extensions_cubit.dart';
import 'package:unyo/application/cubits/home_cubit.dart';
import 'package:unyo/application/cubits/login_cubit.dart';
import 'package:unyo/application/cubits/manga_advanced_search_cubit.dart';
import 'package:unyo/application/cubits/manga_cubit.dart';
import 'package:unyo/application/cubits/manga_details_cubit.dart';
import 'package:unyo/application/cubits/media_list_cubit.dart';
import 'package:unyo/application/cubits/settings_cubit.dart';
import 'package:unyo/application/cubits/tabs_cubit.dart';
import 'package:unyo/application/cubits/video_cubit.dart';

import '../support/test_deps.dart';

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

    // The other direction: a registration lost in a merge leaves only the mock.
    // `T` is the type parameter of the override helper.
    final List<String> stale =
        testTypes.difference(<String>{...locatorTypes, 'T'}).toList()..sort();
    expect(
      stale,
      isEmpty,
      reason:
          'TestDeps mocks types the locator does not register: '
          '${stale.join(', ')}. Restore the registration or drop the mock.',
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

  test('TestDeps resolves every cubit registerApplicationCubits registers', () async {
    final String locator = File('lib/core/di/locator.dart').readAsStringSync();
    final Set<String> registered = RegExp(r'registerFactory<\s*(\w+)\s*>')
        .allMatches(locator)
        .map((RegExpMatch match) => match.group(1)!)
        .toSet();
    expect(registered, isNotEmpty);

    final Map<String, void Function(TestDeps)> resolvers =
        <String, void Function(TestDeps)>{
      'LoginCubit': (TestDeps deps) => addTearDown(deps.cubit<LoginCubit>().close),
      'HomeCubit': (TestDeps deps) => addTearDown(deps.cubit<HomeCubit>().close),
      'TabsCubit': (TestDeps deps) => addTearDown(deps.cubit<TabsCubit>().close),
      'AnimeCubit': (TestDeps deps) => addTearDown(deps.cubit<AnimeCubit>().close),
      'MangaCubit': (TestDeps deps) => addTearDown(deps.cubit<MangaCubit>().close),
      'ExtensionsCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<ExtensionsCubit>().close),
      'MediaListCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<MediaListCubit>().close),
      'CalendarCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<CalendarCubit>().close),
      'AnimeDetailsCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<AnimeDetailsCubit>().close),
      'MangaDetailsCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<MangaDetailsCubit>().close),
      'SettingsCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<SettingsCubit>().close),
      'AnimeAdvancedSearchCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<AnimeAdvancedSearchCubit>().close),
      'MangaAdvancedSearchCubit': (TestDeps deps) =>
          addTearDown(deps.cubit<MangaAdvancedSearchCubit>().close),
      'VideoCubit': (TestDeps deps) => addTearDown(deps.cubit<VideoCubit>().close),
    };

    expect(
      resolvers.keys.toSet(),
      registered,
      reason:
          'Every cubit registered by registerApplicationCubits must be resolved '
          'here; update this map and supply any new arguments in '
          'registerApplicationCubits/TestDeps.',
    );

    final TestDeps deps = await TestDeps.setUp();
    addTearDown(TestDeps.tearDown);
    for (final MapEntry<String, void Function(TestDeps)> entry in resolvers.entries) {
      try {
        entry.value(deps);
      } catch (error, stackTrace) {
        fail(
          '${entry.key} could not be constructed from TestDeps overrides; add '
          'the missing mock to _registerDefaults() or supply the new cubit '
          'argument in registerApplicationCubits. Error: $error\n$stackTrace',
        );
      }
    }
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
