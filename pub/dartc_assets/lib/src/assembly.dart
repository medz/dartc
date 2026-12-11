import 'dart:io';
import 'dart:typed_data';

import 'image.dart';
import 'supply.dart';

/// The code asset IDs that a program references after tree shaking.
final class AssetDemands() {
  /// The IDs of the `@Native` declarations that the program calls.
  final ids = <String>{};

  /// Whether the program calls `DynamicLibrary.codeAsset`, whose ID may be
  /// any.
  bool anyId = false;
}

/// A reason that the assets of a program cannot be placed.
final class AssetFailure(final String message) implements Exception {
  @override
  String toString() => message;
}

/// The files that an executable loads, and what was done for each asset ID.
final class AssetAssembly(
  /// The files, by their paths relative to the executable's directory.
  final Map<String, Uint8List> files,

  /// A line for each asset ID, sorted by ID.
  final List<String> report,
) {
  /// Throws [AssetFailure] if placing the files beside [executable] would
  /// replace a file with other contents.
  void checkBeside(String executable) {
    final directory = File(executable).absolute.parent.path;
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      final file = File('$directory/$name');
      if (!file.existsSync()) continue;
      if (!_same(file.readAsBytesSync(), bytes)) {
        throw AssetFailure(
          '${file.path} exists with other contents; remove it or build '
          'into another directory.',
        );
      }
    }
  }

  /// Writes the files beside [executable].
  void placeBeside(String executable) {
    final directory = File(executable).absolute.parent.path;
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      final file = File('$directory/$name');
      file.parent.createSync(recursive: true);
      // Replaces the file only once it is complete.
      final staged = File('${file.path}.tmp-$pid')
        ..writeAsBytesSync(bytes, flush: true);
      staged.renameSync(file.path);
    }
  }
}

/// Places the supplies that [demands] reference, for programs for [target],
/// which is named as `Target.label` names it.
///
/// A referenced ID without a supply is looked up in the process. Throws
/// [AssetFailure] if a library file is missing, cannot be loaded on
/// [target], or is placed under the name of another.
AssetAssembly assembleAssets(
  AssetDemands demands,
  Map<String, CodeSupply> supplies,
  String target,
) {
  final files = <String, Uint8List>{};
  final owners = <String, String>{};
  final report = <String>[
    if (demands.anyId)
      'DynamicLibrary.codeAsset may name any asset, so every supply is placed.',
  ];
  final ids = {...supplies.keys, ...demands.ids}.toList()..sort();
  for (final id in ids) {
    final supply = supplies[id];
    if (supply == null) {
      report.add('$id: no supply, looked up in the process');
      continue;
    }
    if (!demands.anyId && !demands.ids.contains(id)) {
      report.add('$id: not referenced, left out');
      continue;
    }
    report.add(
      '$id: ${switch (supply) {
        LibraryFile(:final path, :final name) => 'lib/$name, from $path',
        SystemLibrary(:final name) => 'the system library $name',
        InProcess() => 'the process',
      }}',
    );
    if (supply is! LibraryFile) continue;
    final bytes = _read(id, supply.path);
    if (libraryMismatch(bytes, supply.name, target) case final reason?) {
      throw AssetFailure('Asset $id: $reason');
    }
    final name = 'lib/${supply.name}';
    if (files[name] case final other? when !_same(other, bytes)) {
      throw AssetFailure(
        'Assets ${owners[name]} and $id both place $name with different '
        'contents.',
      );
    }
    files[name] = bytes;
    owners[name] ??= id;
  }
  return AssetAssembly(files, report);
}

Uint8List _read(String id, String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw AssetFailure('Asset $id: $path does not exist.');
  }
  return file.readAsBytesSync();
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
