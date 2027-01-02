import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'image.dart';
import 'supply.dart';

/// Why [name] cannot identify a unique NUL-terminated UTF-8 string.
/// This applies to supplies, Dart literals and native annotations alike.
String? nativeNameProblem(String name) {
  for (final point in name.runes) {
    if (point == 0) return 'NUL';
    // UTF-8 would encode this as a different, valid name containing U+FFFD.
    if (point >= 0xd800 && point <= 0xdfff) return 'an unpaired surrogate';
  }
  return null;
}

/// That something called [name] needs the C library of Linux, and where the
/// program or a file of C says so.
final class SystemUse(
  final String name,
  final String path, [
  final int line = 1,
  final int column = 1,
]);

/// Both code generation and placement see the same supply for every ID.
final class AssetDemands([Map<String, CodeSupply> given = const {}]) {
  /// A snapshot shared by selection, reporting and placement.
  final Map<String, CodeSupply> supplies = Map.unmodifiableOf(given);

  this {
    for (final MapEntry(key: id, value: supply) in supplies.entries) {
      _checkName(id, 'ID', id);
      final name = switch (supply) {
        LibraryFile(:final path) => path,
        SystemLibrary(:final name) => name,
        InProcess() => null,
      };
      if (name != null) _checkName(id, 'library name', name);
    }
  }

  static void _checkName(String id, String field, String value) {
    if (nativeNameProblem(value) case final reason?) {
      throw AssetFailure('Asset ${jsonEncode(id)}: $field contains $reason.');
    }
  }

  late final _linux = Map<String, CodeSupply>.unmodifiableOf({
    for (final MapEntry(:key, :value) in supplies.entries)
      key: value is LibraryFile ? value.forLinux : value,
  });

  /// One selection shared by the lookup code, file placement and reports.
  Map<String, CodeSupply> suppliesFor(String target) =>
      target.startsWith('linux_') ? _linux : supplies;

  /// The files among [supplies] whose code becomes part of the program.
  late final Map<String, LibraryFile> linked = {
    for (final MapEntry(key: id, value: supply) in supplies.entries)
      if (supply is LibraryFile && _isLinkable(supply.path)) id: supply,
  };

  /// The IDs of the `@Native` declarations that the program calls.
  final ids = <String>{};

  /// Known IDs passed to `DynamicLibrary.codeAsset`. Unlike a native symbol,
  /// a named library cannot fall back to the process.
  final libraries = <String>{};

  /// Whether a call to `DynamicLibrary.codeAsset` can name any supply.
  bool anyId = false;

  /// Whether the code for [other] is right here too.
  bool hasSuppliesOf(AssetDemands other) =>
      supplies.length == other.supplies.length &&
      supplies.entries.every(
        (e) => switch ((e.value, other.supplies[e.key])) {
          (LibraryFile(:final path), LibraryFile(path: final own)) =>
            path == own,
          (SystemLibrary(:final name), SystemLibrary(name: final own)) =>
            name == own,
          (InProcess(), InProcess()) => true,
          _ => false,
        },
      );

  /// Demands all that [other] does.
  void demandAllOf(AssetDemands other) {
    ids.addAll(other.ids);
    libraries.addAll(other.libraries);
    anyId |= other.anyId;
  }

  /// What the program needs the C library of Linux for without naming it.
  final systemUses = <SystemUse>[];

  /// Whether the program can open the supply for [id].
  bool uses(String id) => anyId || ids.contains(id) || libraries.contains(id);

  /// The first ID that places each library used on [target], by file name.
  Map<String, String> bundledFor(String target) {
    final names = <String, String>{};
    for (final MapEntry(key: id, value: supply) in suppliesFor(
      target,
    ).entries) {
      if (supply is LibraryFile && uses(id) && !linked.containsKey(id)) {
        names.putIfAbsent(supply.name, () => id);
      }
    }
    return names;
  }

  /// Check the referenced images against a `Target.label` before writing.
  AssetAssembly assemble(String target) => _assemble(this, target);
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
  /// [publish] writes the executable once every file is ready, so a failure
  /// there or before it keeps the previous files.
  Future<void> placeBeside(
    String executable,
    Future<void> Function() publish,
  ) async {
    if (files.isEmpty) return publish();
    final directory = File(executable).absolute.parent.path;
    final stage = _placing(files.keys.first, directory, () {
      final lib = Directory('$directory/lib')..createSync(recursive: true);
      return lib.createTempSync('.dartc-');
    });
    try {
      final staged = {
        for (final MapEntry(key: name, value: bytes) in files.entries)
          name: _placing(name, directory, () {
            // No file can replace a directory. Tell before publishing.
            if (Directory('$directory/$name').existsSync()) {
              throw FileSystemException('it is a directory');
            }
            // Let the destination volume decide which names alias one another.
            // Claim all names in a private directory first.
            final leaf = name.substring(name.lastIndexOf('/') + 1);
            return File('${stage.path}/$leaf')
              ..createSync(exclusive: true)
              ..writeAsBytesSync(bytes, flush: true);
          }),
      };
      await publish();
      for (final MapEntry(key: name, value: file) in staged.entries) {
        _placing(name, directory, () => file.renameSync('$directory/$name'));
      }
    } finally {
      stage.deleteSync(recursive: true);
    }
  }

  T _placing<T>(String name, String directory, T Function() action) {
    try {
      return action();
    } on FileSystemException catch (error) {
      throw AssetFailure(
        'Asset ${_owners[name]}: cannot place $name ($directory/$name): '
        '${error.osError ?? error.message}',
      );
    }
  }
}

AssetAssembly _assemble(AssetDemands demands, String target) {
  final supplies = demands.suppliesFor(target);
  final files = <String, Uint8List>{};
  final owners = <String, String>{};
  final installNames = <String, String>{};
  // The names that can satisfy a library in this bundle. glibc compares a
  // SONAME with the unexpanded argument of dlopen. dyld compares absolute
  // paths, and moving the executable can make any prefix its directory.
  final claim = target.startsWith('linux')
      ? RegExp(r'^\$ORIGIN/(lib/[^/]+)$')
      : RegExp(r'^/(?:.*/)?(lib/[^/]+)$');
  final report = <String>[
    if (demands.anyId)
      'DynamicLibrary.codeAsset may name any asset, so every supply is placed.',
  ];
  final ids = {...supplies.keys, ...demands.ids, ...demands.libraries}.toList()
    ..sort();
  for (final id in ids) {
    final supply = supplies[id];
    if (supply == null) {
      final actions = [
        if (demands.ids.contains(id)) 'looked up in the process',
        if (demands.libraries.contains(id)) 'no named code asset',
      ];
      report.add('$id: no supply, ${actions.join(', ')}');
      continue;
    }
    if (!demands.uses(id)) {
      report.add('$id: not referenced, left out');
      continue;
    }
    report.add('$id: ${_placeOf(demands, id, supply)}');
    if (supply is! LibraryFile || demands.linked.containsKey(id)) continue;
    final bytes = _read(id, supply.path);
    final image = inspectLibrary(bytes, supply.name, target);
    if (image.problem case final reason?) {
      throw AssetFailure('Asset $id: $reason (${supply.path})');
    }
    final name = 'lib/${supply.name}';
    if (image.installName case final install?) installNames[name] = install;
    if (files[name] case final other?) {
      final owner = owners[name]!;
      final first = demands.supplies[owner] as LibraryFile;
      final next = demands.supplies[id] as LibraryFile;
      if (first.name != next.name) {
        throw AssetFailure(
          'Assets $owner (${first.name}) and $id (${next.name}) '
          'both place $name.',
        );
      }
      if (!_same(other, bytes)) {
        throw AssetFailure(
          'Assets $owner and $id both place $name with different contents.',
        );
      }
    }
    files[name] = bytes;
    owners[name] ??= id;
  }
  // A loader can satisfy a path from a resident image's own name, even
  // when the requested file is absent.
  for (final MapEntry(key: file, value: install) in installNames.entries) {
    final path = claim.firstMatch(install)?.group(1);
    if (owners[path] case final id? when path != file) {
      throw AssetFailure(
        'Asset ${owners[file]} ($file) declares install name $install, '
        'which can replace asset $id at $path.',
      );
    }
  }
  return AssetAssembly._(files, report, owners);
}

/// Where a program finds the asset [id].
String _placeOf(AssetDemands demands, String id, CodeSupply supply) {
  if (demands.linked[id] case LibraryFile(:final path)?) {
    if (!demands.libraries.contains(id)) {
      return 'linked into the program, from $path';
    }
    throw AssetFailure(
      'Asset $id: DynamicLibrary.codeAsset cannot open $path, '
      'which is linked into the program.',
    );
  }
  return switch (supply) {
    LibraryFile(:final path, :final name) => 'lib/$name, from $path',
    SystemLibrary(:final name) => 'the system library $name',
    InProcess() => 'the process',
  };
}

/// Whether the file at [path] is an object or a library of objects. What is
/// wrong with a file that cannot be read is told once something uses it.
bool _isLinkable(String path) {
  try {
    final file = File(path).openSync();
    try {
      return isLinkable(file);
    } finally {
      file.closeSync();
    }
  } on FileSystemException {
    return false;
  }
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
