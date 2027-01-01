import 'dart:io';

import 'package:dartc_assets/dartc_assets.dart';

/// Another version of `package:hooks` than 2 has another protocol. Its
/// [documentation](https://pub.dev/documentation/hooks/latest/) tells what a
/// hook reads and writes, and that of
/// [code assets](https://pub.dev/documentation/code_assets/latest/) adds what
/// these are.
const protocolVersion = 2;

const _codeAsset = 'code_assets/code';

/// What the hooks of programs for [target], named as `Target.label` names it,
/// are told of it.
Map<String, Object> configFor(String target) {
  final [os, architecture] = target.split('_');
  return {
    'build_asset_types': [_codeAsset],
    'extensions': {
      'code_assets': {
        'link_mode_preference': 'prefer_dynamic',
        // The oldest macOS that dartc's executables load on.
        if (os == 'macos')
          'macos': {
            'deployment_version': {'major': 11, 'minor': 0, 'patch': 0},
            'target_version': 11,
          },
        'target_architecture': architecture,
        'target_os': os,
      },
    },
    // Link hooks are not run, so build hooks give every asset to the program.
    'linking_enabled': false,
  };
}

/// An asset as the protocol writes it: its type, and what it is.
typedef EncodedAsset = Map<String, Object?>;

/// What the build hook of a package wrote.
final class HookOutput(
  /// What supplies each code asset, by its ID.
  final Map<String, CodeSupply> supplies,

  /// Why dartc cannot place each other code asset, by its ID.
  final Map<String, String> refused,

  /// The assets for the hooks of the packages that depend on this one.
  final List<EncodedAsset> forBuild,

  /// The files and directories that the hook read.
  final List<Uri> dependencies,
) {
  /// The files that the output names.
  Iterable<Uri> get files => [
    for (final supply in supplies.values)
      if (supply is LibraryFile) Uri.file(supply.path),
  ];
}

/// Reads the [json] that the build hook of [package] wrote.
///
/// Throws [AssetFailure] if the hook tells that it failed or the output breaks
/// the protocol.
HookOutput readOutput(String package, Object? json) =>
    _OutputReader(package).read(json);

final class _OutputReader(final String _package) {
  final _supplies = <String, CodeSupply>{};
  final _refused = <String, String>{};

  Never _invalid(String what) => throw AssetFailure(
    'The build hook of $_package wrote an invalid output: $what',
  );

  /// The value at [key], which is a [T] in the protocol.
  T _at<T>(Object? json, String key) => switch (json) {
    Map() when json[key] is T => json[key] as T,
    _ => _invalid('$key is not as the protocol of hooks tells.'),
  };

  /// The items at [key], or none if it is absent.
  List<T> _all<T>(Object? json, String key) => [
    for (final item in _at<List<Object?>?>(json, key) ?? const [])
      if (item is T)
        item
      else
        _invalid('$key are not as the protocol of hooks tells.'),
  ];

  HookOutput read(Object? json) {
    if (_at<String>(json, 'status') != 'success') {
      final details = _at<Object?>(json, 'failure_details');
      throw AssetFailure(
        'The build hook of $_package failed: ${_at<String>(details, 'type')}.',
      );
    }
    if (_at<Map<String, Object?>?>(json, 'assets_for_linking')
        case final assets? when assets.isNotEmpty) {
      _invalid('it has assets for link hooks, which are not run.');
    }
    for (final asset in _all<EncodedAsset>(json, 'assets')) {
      final type = _at<String>(asset, 'type');
      if (type != _codeAsset) _invalid('an asset has the type "$type".');
      _readCode(_at<Object?>(asset, 'encoding'));
    }
    return HookOutput(_supplies, _refused, _all(json, 'assets_for_build'), [
      for (final path in _all<String>(json, 'dependencies')) Uri.file(path),
    ]);
  }

  void _readCode(Object? code) {
    final id = _at<String>(code, 'id');
    if (!id.startsWith('package:$_package/')) {
      _invalid('"$id" does not start with "package:$_package/".');
    }
    if (_supplies.containsKey(id) || _refused.containsKey(id)) {
      _invalid('"$id" is there twice.');
    }
    final mode = _at<Object?>(code, 'link_mode');
    switch (_at<String>(mode, 'type')) {
      case 'dynamic_loading_bundle' || 'static':
        final file = File(_at(code, 'file'));
        if (!file.isAbsolute) {
          _invalid('the file of "$id" has a relative path, ${file.path}.');
        }
        if (!file.existsSync()) {
          _invalid('the file of "$id" does not exist: ${file.path}.');
        }
        _supplies[id] = LibraryFile(file.path);
      case 'dynamic_loading_system':
        _supplies[id] = SystemLibrary(_at(mode, 'uri'));
      case 'dynamic_loading_process':
        _supplies[id] = const InProcess();
      case 'dynamic_loading_executable':
        _refused[id] = 'Not supported yet: LookupInExecutable for $id.';
      case final other:
        _refused[id] =
            '"$id" has a link mode "$other", which dartc does not link.';
    }
  }
}
