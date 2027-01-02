import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'files.dart';
import 'options.dart';

/// Where dartc keeps what does not belong to a project.
final String cache = Directory(
  Cache.place(Platform.environment) ??
      (throw UsageError(
        'Name a directory in DARTC_CACHE, where dartc can keep packages.',
      )),
).absolute.path;

String _placeOf(String name, String? versions) {
  final text = versions == null ? name : '$name@$versions';
  return '$cache/packages/${Uri.encodeComponent(text)}';
}

/// The first line about a package that was fetched. Each server has packages of
/// its own.
String get _origin =>
    '# From ${jsonEncode(Platform.environment['PUB_HOSTED_URL'] ?? 'pub.dev')}\n';

/// Whether the package [name] was run without a project, in the latest version
/// or that of [versions], and came from the server that is used now.
bool wasFetched(String name, [String? versions]) {
  final pubspec = File('${_placeOf(name, versions)}/pubspec.yaml');
  return pubspec.existsSync() && pubspec.readAsStringSync().startsWith(_origin);
}

/// Gets the package [name] with what it needs into a directory of its own, and
/// gives that. It has the latest of its [versions], by default of all, as of
/// the last day, or a former one if no server answers. What came with a single
/// version stays.
///
/// Throws [UsageError] if there is no such package, and then tells which of the
/// project are [near].
Future<String> fetch(String name, String? versions, List<String> near) async {
  final place = _placeOf(name, versions);
  final pubspec = File('$place/pubspec.yaml'), asked = File('$place/asked');
  final text =
      '$_origin'
      'name: your_${name}_command\n'
      'environment: {sdk: ^${StandardLibraries.language}.0}\n'
      'dependencies: {$name: ${jsonEncode(versions ?? 'any')}}\n';
  final isThere =
      pubspec.existsSync() &&
      pubspec.readAsStringSync() == text &&
      isConfigured(place);
  final isOne = versions?.contains(RegExp(r'^\d\S*$')) ?? false;
  if (isThere && isOne) return place;
  if (isThere && asked.existsSync()) {
    final age = DateTime.now().difference(asked.lastModifiedSync());
    if (age < const Duration(days: 1)) return place;
  }
  // Another dartc can read it now.
  if (!isThere) {
    writeOutput(utf8.encode(text), pubspec.path, isExecutable: false);
  }
  // Without a server, the next day is early enough to ask again.
  asked.writeAsStringSync('');
  try {
    await getPackages(
      place,
      language: StandardLibraries.language,
      change: const Change(updated: []),
    );
  } on Exception catch (failure) {
    if (isThere) return place;
    Directory(place).deleteSync(recursive: true);
    // The first reason, as nothing else is needed.
    // It names the server if that is not the usual one.
    final isMissing = RegExp('^$name( from \\S+)? cannot be found');
    if (!isMissing.hasMatch('$failure')) rethrow;
    throw UsageError(
      'There is no command, file or package "$name".'
      '${near.isEmpty ? '' : ' Did you mean ${near.join(' or ')}?'}\n'
      'Run "dartc --help" for the commands.',
    );
  }
  return place;
}
