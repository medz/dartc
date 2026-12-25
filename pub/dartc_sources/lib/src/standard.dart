import 'dart:io';

import 'cache.dart';

/// The `dart:` libraries that programs can use.
final class StandardLibraries(
  /// Dart files by their paths below `lib/`.
  final Map<String, String> files, {

  /// What the [cache] calls the outline that the analyzer links of each file,
  /// by its path below `lib/`, if a compiler was built with that.
  final Map<String, String> outlines = const {},

  /// Where the outlines are kept, if anywhere.
  final Cache? cache,

  /// Names what decides which errors a compiler finds that was built with
  /// these libraries.
  final String? checker,
}) {
  /// Reads the libraries in the repository [checkout].
  static StandardLibraries read(Uri checkout) {
    final lib = Directory.fromUri(checkout.resolve('pub/dartc_libraries/lib/'));
    return StandardLibraries({
      for (final path in [
        for (final file in lib.listSync(recursive: true))
          if (file.path.endsWith('.dart'))
            file.uri.path.substring(lib.uri.path.length),
      ]..sort())
        path: File.fromUri(lib.uri.resolve(path)).readAsStringSync(),
    });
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

  /// The library for the compiler itself, whose collector it lets it steer.
  static const _collector = 'dartc.collector';

  /// The version of the language that dartc compiles, which is also that of a
  /// library that names none.
  static const language = '3.14';

  /// [language] as the version of a release, which tools expect to read.
  static const _version = '$language.0';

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

  /// What [files] calls the file at the absolute [path], if it is below
  /// [sources].
  static String? nameOf(String path) => path.startsWith(_root)
      ? path.substring(_root.length).replaceAll(r'\', '/')
      : null;

  static final _root = '$sources${Platform.pathSeparator}';

  /// What `fromEnvironment` and configurable imports know, with [declared].
  /// [Configurable URIs](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21047-L21062)
  static Map<String, String> environment(Map<String, String> declared) => {
    for (final name in public) 'dart.library.$name': 'true',
    'dart.library.$_collector': 'true',
    ..._facts,
    ...declared,
  };

  static const _facts = {'dart.vm.product': 'true', 'dart.version': _version};

  /// Gives each file with its path below [place] to [add], and what the
  /// analyzer reads about the libraries. `dart:dartc.` begins the names of
  /// those that are no part of the language.
  void install(void Function(String path, String text) add) {
    void put(String path, String text) => add(pathOf(path), text);
    files.forEach((path, text) => put('lib/$path', text));
    describe(_mains, put);
  }

  /// What follows `dart:` in the name of each library.
  Iterable<String> get names => _mains.keys;

  Map<String, String> get _mains => {
    for (final path in files.keys)
      if (path.split('/') case [final name, final file]
          when file == '$name.dart')
        public.contains(name) ? name : 'dartc.$name': path,
  };

  /// Gives what the analyzer reads about libraries whose main files below
  /// `lib/` are [mains], with its path to [add].
  static void describe(
    Map<String, String> mains,
    void Function(String path, String text) add,
  ) {
    add('version', _version);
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
