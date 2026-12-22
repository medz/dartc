import 'dart:io';

/// The `dart:` libraries that programs can use.
final class StandardLibraries._(
  /// Dart files by their paths below `lib/`, and the language's `version`.
  final Map<String, String> files,
) {
  /// Takes what [files] of another instance held.
  new of(Map<String, String> files) : this._(files);

  /// Reads our own libraries in the repository [checkout]. A library that
  /// has none yet gives its declarations only, from the pinned `std`.
  factory read(Uri checkout) {
    final files = <String, String>{};
    void add(String name, Directory directory) {
      final from = directory.uri.path.length;
      for (final file
          in directory.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final path = file.uri.path.substring(from);
        files['$name/$path'] = file.readAsStringSync();
      }
    }

    final std = checkout.resolve('src/sdk/std/');
    files[_version] = File.fromUri(std.resolve(_version)).readAsStringSync();
    final own = {
      if (Directory.fromUri(checkout.resolve('pub/dartc_libraries/lib/'))
          case final written when written.existsSync())
        for (final library in written.listSync().whereType<Directory>())
          library.uri.pathSegments[library.uri.pathSegments.length - 2]:
              library,
    };
    own.forEach(add);
    for (final name in [...public, ..._internal]) {
      if (own.containsKey(name)) continue;
      add(name, Directory.fromUri(std.resolve('lib/$name/')));
    }
    return StandardLibraries._(files);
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
  static const place = '/dartc';

  /// What `fromEnvironment` and conditional imports know, with [declared].
  /// [Conditional imports](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21047-L21062)
  static Map<String, String> environment(Map<String, String> declared) => {
    for (final name in public) 'dart.library.$name': 'true',
    'dart.vm.product': 'true',
    ...declared,
  };

  /// Gives each file with its path below [place] to [add], and what the
  /// analyzer reads about the libraries.
  void install(void Function(String path, String text) add) {
    // The main file of `dart:_http` is `_http/http.dart`.
    final mains = <String, String>{};
    files.forEach((path, text) {
      if (path == _version) return add('$place/$path', text);
      add('$place/lib/$path', text);
      final directory = path.substring(0, path.indexOf('/'));
      final name = directory == 'internal' ? '_internal' : directory;
      final main = name.startsWith('_') ? name.substring(1) : name;
      mains[name] = '$directory/$main.dart';
    });
    add('$place/lib/_internal/allowed_experiments.json', _experiments);
    add(
      '$place/lib/_internal/sdk_library_metadata/lib/libraries.dart',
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
