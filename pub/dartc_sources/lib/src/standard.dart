import 'dart:io';

import 'linked.dart';

/// The `dart:` libraries that programs can use.
final class StandardLibraries(
  final Map<String, String> Function() _read, {

  /// Their outlines, if the analyzer linked them before.
  final LinkedLibraries? linked,
}) {
  /// Dart files by their paths below `lib/`, and the language's `version`.
  late final files = _read();

  /// Reads the libraries in the repository [checkout].
  static StandardLibraries read(Uri checkout) {
    final lib = Directory.fromUri(checkout.resolve('pub/dartc_libraries/lib/'));
    return StandardLibraries(
      () => {
        _version: File.fromUri(checkout.resolve('std/$_version'))
            .readAsStringSync(),
        for (final path in [
          for (final file in lib.listSync(recursive: true))
            if (file.path.endsWith('.dart'))
              file.uri.path.substring(lib.uri.path.length),
        ]..sort())
          path: File.fromUri(lib.uri.resolve(path)).readAsStringSync(),
      },
    );
  }

  /// What a program can import.
  static const public = [
    'async',
    'collection',
    'convert',
    'core',
    'developer',
    'ffi',
    'io',
    'isolate',
    'math',
    'typed_data',
  ];

  static const _version = 'version';

  /// Where the analyzer finds the libraries, which no real file is below.
  static final place = pathOf('');

  /// Where it finds their files, which is also what
  /// `package:dartc_libraries/` means inside them.
  static final sources = pathOf('lib');

  /// The absolute path of this system for [path] below [place]. An absolute
  /// one of Windows has a drive.
  static String pathOf(String path) => Uri.file(
    '${Platform.isWindows ? 'C:/' : '/'}dartc${path.isEmpty ? '' : '/$path'}',
  ).toFilePath();

  /// What `fromEnvironment` and configurable imports know, with [declared].
  /// [Configurable URIs](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21047-L21062)
  static Map<String, String> environment(Map<String, String> declared) => {
    for (final name in public) 'dart.library.$name': 'true',
    'dart.vm.product': 'true',
    ...declared,
  };

  /// The text of the file at the absolute [path].
  String textOf(String path) => files[nameOf(path)]!;

  String get version => linked?.version ?? files[_version]!;

  Iterable<String> get _paths => switch (linked) {
    final linked? => linked.files.keys,
    null => files.keys,
  };

  /// What [files] calls the file at the absolute [path], if it is below
  /// [sources].
  static String? nameOf(String path) =>
      path.startsWith(sources) && path.length > sources.length
      ? path.substring(sources.length + 1).replaceAll(r'\', '/')
      : null;

  /// The libraries by what follows `dart:` in their names.
  Iterable<String> get names => _mains.keys;

  Map<String, String> get _mains => {
    for (final path in _paths)
      if (path.split('/') case [final name, final file]
          when file == '$name.dart')
        public.contains(name) ? name : 'dartc.$name': path,
  };

  /// Gives each file with its path below [place] to [add], and what the
  /// analyzer reads about the libraries. `dart:dartc.` begins the names of
  /// those that are no part of the language.
  void install(void Function(String path, String text) add) {
    // The analyzer asks for the text of a linked file only to resolve it.
    for (final path in _paths) {
      if (path != _version) {
        add(pathOf('lib/$path'), linked == null ? files[path]! : '');
      }
    }
    describe(_mains, version, (path, text) => add(pathOf(path), text));
  }

  /// Gives what the analyzer reads about libraries of the language [version],
  /// whose main files below `lib/` are [mains], with its path to [add].
  static void describe(
    Map<String, String> mains,
    String version,
    void Function(String path, String text) add,
  ) {
    add(_version, version);
    add('lib/_internal/allowed_experiments.json', _experiments);
    add(
      'lib/_internal/sdk_library_metadata/lib/libraries.dart',
      [
        'const Map<String, LibraryInfo> libraries = const {',
        for (final MapEntry(key: name, value: main) in mains.entries)
          "'$name': const LibraryInfo('$main'),",
        '};',
      ].join('\n'),
    );
  }

  static const _experiments =
      '{"version": 1, "experimentSets": {"none": []}, '
      '"sdk": {"default": {"experimentSet": "none"}}}';
}
