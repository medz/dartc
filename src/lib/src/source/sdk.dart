import 'dart:convert';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:dartc_driver/dartc_driver.dart' show StandardLibraries;

import 'patch.dart';
import 'sdk_files.dart';

/// The files the analyzer sees, with the libraries that can be compiled.
final class SdkSources(
  final SdkFiles files,
  final List<String> names, {

  /// The libraries that `pub/` compiles programs with.
  required final StandardLibraries standard,
  final Map<String, String> declared = const {},

  /// How the program finds each code asset ID, which `dart:ffi` looks up.
  final Map<String, String> assets = const {},
}) {
  static const _place = '/dartc-sdk';
  String get root => '$_place/std';

  /// Shares the SDK's files with a compilation that has these declarations.
  SdkSources withEnvironment(Map<String, String> declared) =>
      declared.isEmpty && this.declared.isEmpty
      ? this
      : SdkSources(
          files,
          names,
          standard: standard,
          declared: declared,
          assets: assets,
        );

  /// Shares the SDK's files with a program that finds its assets so.
  SdkSources withAssets(Map<String, String> assets) =>
      assets.isEmpty && this.assets.isEmpty
      ? this
      : SdkSources(
          files,
          names,
          standard: standard,
          declared: declared,
          assets: assets,
        );

  /// What `fromEnvironment` knows.
  late final Map<String, String> environment = {
    for (final name in names)
      if (!name.startsWith('_')) 'dart.library.$name': 'true',
    'dart.vm.product': 'true',
    ...declared,
  };

  /// Makes [to] show the libraries as they are compiled.
  void install(OverlayResourceProvider to) {
    files.forEach((path, text) {
      to.setOverlay(
        path,
        content: switch (path) {
          _ when path == '$root/lib/core/core.dart' => '$text\n$_values',
          _ when path == '$root/lib/ffi/ffi.dart' => '$text\n$_assets',
          _ => text,
        },
        modificationStamp: 0,
      );
    });
  }

  String get _values => [
    'const _environment = <String, String>{',
    for (final MapEntry(:key, :value) in environment.entries)
      '  ${_quote(key)}: ${_quote(value)},',
    '};\n',
  ].join('\n');

  /// Each asset ID followed by how it is found, which needs no map.
  String get _assets => [
    'const _assets = <String>[',
    for (final MapEntry(:key, :value) in assets.entries)
      '  ${_quote(key)}, ${_quote(value)},',
    '];\n',
  ].join('\n');

  // Only code units enter the string literal, including for an unpaired surrogate.
  static String _quote(String text) =>
      "'${[for (final unit in text.codeUnits) '\\u${unit.toRadixString(16).padLeft(4, '0')}'].join()}'";

  /// The libraries that can be compiled, by their URIs.
  List<String> get libraries => [
    for (final name in names) 'dart:$name',
    for (final path in files.keys)
      if (path.contains('/_heap/')) 'dart:_heap/${path.split('/').last}',
  ];

  /// Whether the library at [uri], one of [libraries], is part of the runtime.
  bool isRuntime(String uri) => uri.startsWith('dart:_heap/');
}

/// The official SDK, its native patches and our patches for [systems].
final class SdkLayers(
  final SdkFiles files,
  final StandardLibraries standard,
  final List<String> systems,
) {
  /// The libraries that official code for native programs uses inside.
  static const _hidden = ['_compact_hash', '_vm'];

  /// The libraries that need no more than the official patches.
  static const _whole = ['collection', 'nativewrappers'];

  /// The libraries without the official patches. These would make programs
  /// reach `dart:io`, for what is not supported, or use ports of the VM.
  static const _unpatched = ['developer', 'isolate'];

  static const _place = SdkSources._place;
  static const _lib = '$_place/std/lib';

  late final Set<String> _names = {
    ..._whole,
    for (final path in files.keys)
      if (path.startsWith('native/')) path.split('/')[1],
  };

  String _read(String path) => files[path.substring(_place.length + 1)]!;

  /// Applies the patches and lays out the files at the paths the analyzer uses.
  SdkSources merge() {
    final manifest = jsonDecode(_read('$_lib/libraries.json')) as Map;
    final libraries =
        (manifest['vm_common'] as Map)['libraries'] as Map<String, Object?>;
    final result = {
      for (final MapEntry(key: path, value: text) in files.entries)
        if (path.startsWith('std/')) '$_place/$path': text,
    };
    for (final MapEntry(key: name, value: library) in libraries.entries) {
      if (!_names.contains(name)) continue;
      library as Map<String, Object?>;
      final patches = _unpatched.contains(name)
          ? const <String>[]
          : _official(library['patches']);
      // Install the declarations from these files in their patched libraries.
      for (final path in patches) {
        result.remove(path);
      }
      result.addAll(
        _library('$_lib/${library['uri']}', patches, {
          for (final path in files.keys)
            if (_isOwn(path, name)) '$_place/$path': files[path]!,
        }),
      );
    }
    for (final MapEntry(key: path, value: text) in files.entries) {
      if (path.startsWith('heap/') && path.endsWith('.dart')) {
        result['$_lib/_$path'] = text;
      }
    }
    final names = result.keys.where((path) => path.contains('/_heap/'));
    result['$_lib/_heap/heap.dart'] = [
      for (final path in names) "export '${path.split('/').last}';\n",
    ].join();
    result.addAll(_register(libraries));
    return SdkSources(result, _names.toList(), standard: standard);
  }

  /// Whether the file at [path] patches the library [name] for [systems].
  bool _isOwn(String path, String name) =>
      path.endsWith('.dart') &&
      switch (path.split('/')) {
        ['native', final library, _] => library == name,
        ['native', final library, final system, _] =>
          library == name && systems.contains(system),
        _ => false,
      };

  /// The official patches given as one path or as a list, and their parts.
  List<String> _official(Object? given) {
    final paths = switch (given) {
      String() => [given],
      List() => given.cast<String>(),
      _ => const <String>[],
    };
    return [
      for (final path in paths) ...['$_lib/$path', ..._partsOf('$_lib/$path')],
    ];
  }

  Map<String, String> _library(
    String main,
    List<String> official,
    Map<String, String> own,
  ) {
    final directory = main.substring(0, main.lastIndexOf('/') + 1);
    String relative(String path) => path.startsWith(directory)
        ? path.substring(directory.length)
        : throw StateError('$path is not in $directory.');
    final files = {
      for (final path in [main, ..._partsOf(main)]) relative(path): _read(path),
    };
    final first = patchLibrary(files, relative(main), {
      for (final path in official) path: _read(path),
    }, added: 'official');
    final second = patchLibrary(first, relative(main), own, added: 'native');
    return {
      for (final MapEntry(key: path, value: text) in second.entries)
        '$directory$path': text,
    };
  }

  List<String> _partsOf(String path) {
    final unit = parseString(
      content: _read(path),
      path: path,
      featureSet: FeatureSet.latestLanguageVersion(),
      throwIfDiagnostics: false,
    ).unit;
    return [
      for (final part in unit.directives.whereType<PartDirective>())
        Uri.file(path).resolve(part.uri.stringValue!).toFilePath(),
    ];
  }

  /// Adds the libraries that the analyzer does not know to its list.
  Map<String, String> _register(Map<String, Object?> libraries) {
    final path = '$_lib/_internal/sdk_library_metadata/lib/libraries.dart';
    final text = _read(path);
    const start = 'const Map<String, LibraryInfo> libraries = const {';
    final uris = {
      for (final name in _hidden)
        name: (libraries[name] as Map<String, Object?>)['uri'],
      '_heap': '_heap/heap.dart',
    };
    final added = [
      for (final MapEntry(key: name, value: uri) in uris.entries)
        "\n  '$name': const LibraryInfo('$uri', implementation: true, "
            "documented: false, categories: ''),",
    ];
    if (!text.contains(start)) throw FormatException('$path has no list.');
    return {path: text.replaceFirst(start, '$start${added.join()}')};
  }
}
