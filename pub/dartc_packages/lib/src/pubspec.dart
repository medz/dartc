import 'dart:convert';
import 'dart:io';

import '../yaml.dart';
import 'versions.dart';

const _needsFlutter = 'needs Flutter, which dartc does not support yet';

/// What keeps a command about packages from its end, in words for the user.
final class PackageFailure(final String message) implements Exception {
  @override
  String toString() => message;
}

/// Where a package comes from. Its text tells it from all other places.
sealed class const Source();

/// A server of packages.
final class const Hosted(final String url) extends Source {
  static const usual = 'https://pub.dev';

  @override
  String toString() => url;
}

/// A directory of a commit, branch or tag of a repository of git. A path to a
/// repository starts at the root, unless it is absolute.
final class const Git(
  final String url, {
  required final String ref,
  required final String path,
}) extends Source {
  /// Whether [url] is a path from another directory, and not an address.
  static bool isRelative(String url) =>
      !url.contains(':') && !url.startsWith('/') && !url.startsWith(r'\');

  @override
  String toString() => 'git:$url:$ref:$path';
}

/// A directory, with an absolute path unless it [isRelative] to the root.
final class const Local(final String path, {required final bool isRelative})
    extends Source {
  @override
  String toString() => 'path:$path';
}

/// A package that the user works on here: the root, or a member of the
/// workspace.
final class const Own(final String path) extends Source {
  @override
  String toString() => 'own:$path';
}

/// A package from one source, in any version.
final class Package(final String name, final Source source) {
  this {
    // It becomes part of paths and addresses.
    if (!_form.hasMatch(name)) {
      throw FormatException('That is no name of a package', name);
    }
  }

  static final _form = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$');

  @override
  bool operator ==(Object other) =>
      other is Package && other.name == name && '${other.source}' == '$source';

  @override
  int get hashCode => Object.hash(name, '$source');

  @override
  String toString() => switch (source) {
    Hosted(url: Hosted.usual) || Own() => name,
    Hosted(:final url) => '$name from $url',
    Git(:final url) => '$name from $url',
    Local(:final path) => '$name from $path',
  };
}

/// The versions of a package that another one needs.
typedef Need = ({Package package, Versions versions});

/// What the `pubspec.yaml` of a package says.
/// [Format](https://dart.dev/tools/pub/pubspec)
final class Pubspec._(
  final String name,
  final Version version,

  /// The versions of the SDK that it allows, or null if it does not say.
  final Versions? sdk,

  /// Why nobody can use it with this SDK, whatever its versions, or null.
  final String? problem,
  final List<Need> needs,
  final List<Need> devNeeds,
  final List<Need> overrides,
  final List<String> workspace, {

  /// Whether a workspace around it finds its versions.
  required final bool isMember,
}) {
  /// Reads the values of [all] keys, of a package from [source].
  factory(Map<String, Object?> all, Source source) {
    final reader = _Reader(source);
    final environment = all['environment'];
    final sdk = environment is Map ? environment['sdk'] : null;
    List<Need> own(String key) =>
        source is Own ? reader.needs(all[key]) : const [];
    final name = switch (all['name']) {
      final String name => name,
      _ => throw const FormatException('Expected the name of the package'),
    };
    final needs = reader.needs(all['dependencies']);
    final devNeeds = own('dev_dependencies');
    final overrides = own('dependency_overrides');
    if ([...needs, ...devNeeds].any((need) => need.package.name == name)) {
      throw FormatException('A package cannot need itself', name);
    }
    return ._(
      name,
      switch (all['version']) {
        null => Version(0, 0, 0),
        final version => .parse('$version'),
      },
      sdk == null ? null : _extended(.parse('$sdk')),
      environment is Map && environment['flutter'] != null
          ? _needsFlutter
          : reader.problem,
      needs,
      devNeeds,
      overrides,
      source is Own
          ? switch (all['workspace']) {
              null => const [],
              final List<Object?> paths => [for (final path in paths) '$path'],
              _ => throw const FormatException('Expected a list in workspace'),
            }
          : const [],
      isMember: all['resolution'] == 'workspace',
    );
  }

  /// Reads that in [directory], and what `pubspec_overrides.yaml` replaces of
  /// one that the user works on.
  /// With [text], that is what its file is about to be.
  factory at(String directory, Source source, {String? text}) {
    var path = '$directory/pubspec.yaml';
    try {
      final all = text ?? File(path).readAsStringSync();
      final other = File('$directory/pubspec_overrides.yaml');
      final replaced = source is Own && other.existsSync()
          ? other.readAsStringSync()
          : '';
      final values = <String, Object?>{};
      for (final key in source is Own ? _ownKeys : _keys) {
        path = '$directory/pubspec.yaml';
        final own = values[key] = valueInYaml(all, key);
        if (replaced == '' || !_replaceable.contains(key)) continue;
        path = other.path;
        // One without a value takes that of the package away.
        values[key] = valueInYaml(replaced, key, own);
      }
      path = '$directory/pubspec.yaml';
      if (replaced != '') path = directory;
      return Pubspec(values, source);
    } on FileSystemException {
      throw PackageFailure('There is no $path.');
    } on FormatException catch (failure) {
      throw PackageFailure('$path: ${_told(failure)}');
    }
  }

  static const _keys = ['name', 'version', 'environment', 'dependencies'];
  static const _replaceable = [
    'dependency_overrides',
    'workspace',
    'resolution',
  ];
  static const _ownKeys = [..._keys, 'dev_dependencies', ..._replaceable];

  static String _told(FormatException failure) {
    final FormatException(:message, :source, :offset) = failure;
    if (source is! String) return '$message.';
    if (offset == null) return '$message: $source';
    final line = '\n'.allMatches(source.substring(0, offset)).length + 1;
    return '$message in line $line.';
  }

  /// Packages with null safety that were written for Dart 2 work with Dart 3.
  /// [Dart 3](https://dart.dev/resources/dart-3-migration)
  static Versions _extended(Versions sdk) {
    final lowest = sdk.lowest;
    return lowest != null &&
            lowest.compareTo(Version(2, 12, 0).first) >= 0 &&
            sdk.end == Version(3, 0, 0).first
        ? .between(lowest, Version(4, 0, 0).first)
        : sdk;
  }

  /// Whether its language has null safety, which came with 2.12.
  bool get hasNullSafety => switch (sdk?.lowest) {
    null => false,
    final version => version.compareTo(Version(2, 12, 0).first) >= 0,
  };

  /// The version of the language: that of the oldest SDK it allows.
  String get language => switch (sdk?.lowest) {
    null => '2.7',
    final version => '${version.major}.${version.minor}',
  };
}

final class _Reader(final Source _holder) {
  String? problem;

  List<Need> needs(Object? entries) => switch (entries) {
    null => const [],
    final Map<Object?, Object?> all => [
      for (final MapEntry(:key, :value) in all.entries) ?_need('$key', value),
    ],
    _ => throw const FormatException('Expected packages by their names'),
  };

  Need? _need(String name, Object? value) {
    if (value is! Map) {
      return (
        package: Package(name, Hosted(_server)),
        versions: _versions(value),
      );
    }
    final Source source;
    if (value['path'] case final path?) {
      source = _local('$path');
    } else if (value['git'] case final Object git?) {
      source = _git(git);
    } else if (value['sdk'] != null) {
      final sdk = value['sdk'];
      problem = sdk == 'flutter'
          ? _needsFlutter
          : 'needs $name of the $sdk SDK';
      return null;
    } else {
      source = Hosted(switch (value['hosted']) {
        null => _server,
        final Map<Object?, Object?> hosted => _withoutSlash(
          '${hosted['url'] ?? _server}',
        ),
        final url => _withoutSlash('$url'),
      });
    }
    return (
      package: Package(name, source),
      versions: _versions(value['version']),
    );
  }

  static Versions _versions(Object? text) =>
      text == null ? .any : .parse('$text');

  static final _server = _withoutSlash(
    Platform.environment['PUB_HOSTED_URL'] ?? Hosted.usual,
  );

  static String _withoutSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  Source _local(String path) {
    final isAbsolute =
        path.startsWith('/') ||
        Platform.isWindows && path.contains(RegExp(r'^([A-Za-z]:|\\)'));
    switch (_holder) {
      case Local(path: final around) || Own(path: final around) when isAbsolute:
        return Local(joined(around, path), isRelative: false);
      case Local(path: final around, :final isRelative):
        return Local(joined(around, path), isRelative: isRelative);
      case Own(path: final around):
        return Local(joined(around, path), isRelative: true);
      case Git(:final url, :final ref, path: final around) when !isAbsolute:
        return Git(url, ref: ref, path: _inside(joined(around, path)));
      case Git() || Hosted():
        throw FormatException('Only packages here have others at a path', path);
    }
  }

  Git _git(Object git) {
    final all = git is Map ? git : <Object?, Object?>{'url': git};
    if (all['tag_pattern'] != null) {
      throw const FormatException('Not supported yet: tag_pattern');
    }
    final url = '${all['url']}', ref = '${all['ref'] ?? 'HEAD'}';
    if (url.startsWith('-') || ref.startsWith('-')) {
      throw FormatException('That is no repository', '$url $ref');
    }
    return Git(
      switch (_holder) {
        _ when !Git.isRelative(url) => url,
        Own(path: final around) ||
        Local(path: final around) => joined(around, url),
        _ => throw FormatException('Only packages here have paths', url),
      },
      ref: ref,
      path: _inside(joined('.', '${all['path'] ?? '.'}')),
    );
  }

  /// The [path] in a repository, if it does not lead out of that.
  static String _inside(String path) => leadsOut(path)
      ? throw FormatException('That is not in the repository', path)
      : path;
}

/// The [path] from the directory [around], without steps back where it can be.
/// One that is not absolute starts at `.` or `..`.
String joined(String around, String path) {
  String withSlashes(String path) =>
      Platform.isWindows ? path.replaceAll(r'\', '/') : path;
  final all = withSlashes(path);
  final isAbsolute =
      all.startsWith('/') ||
      Platform.isWindows && all.length > 1 && all[1] == ':';
  final whole = isAbsolute ? all : '${withSlashes(around)}/$all';
  final parts = <String>[];
  for (final part in whole.split('/')) {
    if (part == '..' && parts.isNotEmpty && parts.last != '..') {
      parts.removeLast();
    } else if (part != '.' && part != '') {
      parts.add(part);
    }
  }
  if (whole.startsWith('/')) {
    // Two of them start the name of a server on Windows.
    final isShared = Platform.isWindows && whole.startsWith('//');
    return '${isShared ? '//' : '/'}${parts.join('/')}';
  }
  return parts.isEmpty ? '.' : parts.join('/');
}

/// Whether [path], as [joined] gives it, is not below where it starts.
bool leadsOut(String path) =>
    path.startsWith('/') ||
    '$path/'.startsWith('../') ||
    Platform.isWindows && path.contains(':');

/// [text] as lock files write it: without quotes where YAML takes it for text.
String quoted(String text) =>
    RegExp(
      r'^(?!(?:true|false|null|-+)$)[a-z_-][a-z_0-9-]*$',
      caseSensitive: false,
    ).hasMatch(text)
    ? text
    : jsonEncode(text);
