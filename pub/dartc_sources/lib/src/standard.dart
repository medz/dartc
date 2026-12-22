import 'dart:io';

/// The `dart:` libraries that programs can use.
final class StandardLibraries(
  /// Dart files by their paths below `lib/`, and the language's `version`.
  /// Those of `pub/dartc_libraries` are below `own/`, and those of the
  /// pinned `std` below `std/`.
  final Map<String, String> files,
) {
  /// Reads our own libraries in the repository [checkout]. A library that
  /// has none yet gives its declarations only, from the pinned `std`.
  static StandardLibraries read(Uri checkout) {
    final files = <String, String>{};
    void add(String under, Uri from, FileSystemEntity entry) {
      final found = switch (entry) {
        Directory() => entry.listSync(recursive: true).whereType<File>(),
        _ => [entry as File],
      };
      for (final file in found) {
        if (!file.path.endsWith('.dart')) continue;
        final path = file.uri.path.substring(from.path.length);
        files['$under/$path'] = file.readAsStringSync();
      }
    }

    final std = checkout.resolve('src/sdk/std/');
    files[_version] = File.fromUri(std.resolve(_version)).readAsStringSync();
    final written = checkout.resolve('pub/dartc_libraries/lib/');
    for (final entry in Directory.fromUri(written).listSync()) {
      add('own', written, entry);
    }
    final declared = std.resolve('lib/');
    for (final name in [...public, ..._internal]) {
      if (files.containsKey('own/$name/${_mainOf(name)}.dart')) continue;
      add('std', declared, Directory.fromUri(declared.resolve('$name/')));
    }
    return StandardLibraries(files);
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

  /// What the declarations in `std` refer to.
  static const _internal = ['internal', '_http'];

  static const _version = 'version';

  /// Where the analyzer finds the libraries, which no real file is below.
  static final place = pathOf('');

  /// Where it finds those that `pub/` compiles, which are also what
  /// `package:dartc_libraries/` means inside them.
  static final own = pathOf('lib/own');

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

  /// Gives each file with its path below [place] to [add], and what the
  /// analyzer reads about the libraries. `dart:dartc.` begins the names of
  /// those that are no part of the language.
  void install(void Function(String path, String text) add) {
    final mains = <String, String>{};
    files.forEach((path, text) {
      if (path == _version) return add(pathOf(path), text);
      add(pathOf('lib/$path'), text);
      if (path.split('/') case [_, final directory, final file]
          when file == '${_mainOf(directory)}.dart') {
        final name = switch (directory) {
          'internal' => '_internal',
          _ when path.startsWith('own/') && !public.contains(directory) =>
            'dartc.$directory',
          _ => directory,
        };
        mains[name] = path;
      }
    });
    add(pathOf('lib/_internal/allowed_experiments.json'), _experiments);
    add(
      pathOf('lib/_internal/sdk_library_metadata/lib/libraries.dart'),
      [
        'const Map<String, LibraryInfo> libraries = const {',
        for (final MapEntry(key: name, value: main) in mains.entries)
          "'$name': const LibraryInfo('$main'),",
        '};',
      ].join('\n'),
    );
  }

  /// The main file of `dart:_http` is `_http/http.dart`.
  static String _mainOf(String directory) =>
      directory.startsWith('_') ? directory.substring(1) : directory;

  static const _experiments =
      '{"version": 1, "experimentSets": {"none": []}, '
      '"sdk": {"default": {"experimentSet": "none"}}}';
}
