/// What supplies a code asset to a program.
sealed class const CodeSupply() {
  /// How the program finds the asset, as its lookup table tells.
  String get placement;
}

/// A dynamic library file, placed in `lib/` beside the executable.
final class LibraryFile(final String path) extends CodeSupply {
  /// The name of the placed file.
  String get name => path.split('/').last;

  @override
  String get placement => 'bundled:lib/$name';
}

/// A dynamic library that the system where the program runs has.
final class SystemLibrary(final String name) extends CodeSupply {
  @override
  String get placement => 'system:$name';
}

/// The symbols that the process already has.
final class const InProcess() extends CodeSupply {
  @override
  String get placement => 'process';
}

/// The supplies that `--asset <id>=<supply>` options give, by asset ID.
///
/// Throws [FormatException] if an option has another form or an ID is given
/// twice.
Map<String, CodeSupply> parseAssets(Iterable<String> options) {
  final supplies = <String, CodeSupply>{};
  for (final option in options) {
    final at = option.indexOf('=');
    if (at <= 0 || at == option.length - 1) {
      throw FormatException('Expected --asset <id>=<supply>: $option');
    }
    final id = option.substring(0, at), supply = option.substring(at + 1);
    if (supplies.containsKey(id)) {
      throw FormatException('--asset $id is given twice.');
    }
    supplies[id] = switch (supply) {
      'process' => const InProcess(),
      'system:' => throw FormatException('Expected a library name: $option'),
      _ when supply.startsWith('system:') => SystemLibrary(supply.substring(7)),
      _ => LibraryFile(supply),
    };
  }
  return supplies;
}

/// What the program's lookup table holds for [supplies]: how each asset ID
/// is found.
Map<String, String> placements(Map<String, CodeSupply> supplies) => {
  for (final MapEntry(key: id, value: supply) in supplies.entries)
    id: supply.placement,
};
