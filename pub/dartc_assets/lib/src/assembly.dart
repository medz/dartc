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
final class AssetAssembly._(
  /// The files, by their paths relative to the executable's directory.
  final Map<String, Uint8List> files,

  /// A line for each asset ID, sorted by ID.
  final List<String> report,

  /// The first ID that required each bundled file.
  final Map<String, String> _owners,
) {
  /// Writes the files beside [executable], replacing any of the same names.
  void placeBeside(String executable) {
    if (files.isEmpty) return;
    final directory = File(executable).absolute.parent.path;
    var name = files.keys.first;
    try {
      final lib = Directory('$directory/lib')..createSync(recursive: true);
      // Let the destination volume decide which names alias one another.
      // Claim all names in a private directory before replacing any library.
      final stage = lib.createTempSync('.dartc-');
      try {
        final staged = <String, File>{};
        for (final entry in files.entries) {
          name = entry.key;
          final leaf = name.substring(name.lastIndexOf('/') + 1);
          staged[name] = File('${stage.path}/$leaf')
            ..createSync(exclusive: true)
            ..writeAsBytesSync(entry.value, flush: true);
        }
        for (final entry in staged.entries) {
          name = entry.key;
          entry.value.renameSync('$directory/$name');
        }
      } finally {
        stage.deleteSync(recursive: true);
      }
    } on FileSystemException catch (error) {
      throw AssetFailure(
        'Asset ${_owners[name]}: cannot place $name ($directory/$name): '
        '${error.osError ?? error.message}',
      );
    }
  }
}

/// Selects files for [demands] on [target], given as a `Target.label`.
///
/// An unsupplied `@Native` ID permits process lookup. A call to
/// `DynamicLibrary.codeAsset` needs a supplied ID and may name any supply.
/// Throws [AssetFailure] for unreadable files, incompatible image headers
/// and conflicting contents under the same name.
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
      throw AssetFailure('Asset $id: $reason (${supply.path})');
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
  return AssetAssembly._(files, report, owners);
}

Uint8List _read(String id, String path) {
  try {
    return File(path).readAsBytesSync();
  } on PathNotFoundException {
    throw AssetFailure('Asset $id: $path does not exist.');
  } on FileSystemException catch (error) {
    throw AssetFailure('Asset $id: $path: ${error.osError ?? error.message}');
  }
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
