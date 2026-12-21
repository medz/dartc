/// What supplies a code asset to a program.
sealed class const CodeSupply() {
  /// How the program finds the asset, as its lookup table tells.
  String get placement;
}

/// A dynamic library file, placed in `lib/` beside the executable.
final class LibraryFile._(final String path, final String name)
    extends CodeSupply {
  new(String path) : this._(path, path.substring(path.lastIndexOf('/') + 1));

  /// ELF loaders expand tokens in dlopen's entire argument, including
  /// the basename. Only replace the dollar signs they would interpret.
  /// Keep the byte length so a legal NAME_MAX component still fits.
  LibraryFile get forLinux {
    if (!name.contains(r'$')) return this;
    var start = 0;
    final out = StringBuffer();
    for (var i = name.indexOf(r'$'); i >= 0; i = name.indexOf(r'$', i + 1)) {
      if (!_tokenAt(i + 1)) continue;
      out
        ..write(name.substring(start, i))
        ..write('@');
      start = i + 1;
    }
    if (start == 0) return this;
    out.write(name.substring(start));
    return LibraryFile._(path, out.toString());
  }

  // ELF gABI 8.4.1. Braces delimit the token. Without them the name
  // includes every subsequent ASCII letter, digit and underscore.
  bool _tokenAt(int start) {
    for (final token in const ['LIB', 'ORIGIN', 'PLATFORM']) {
      if (name.startsWith('{$token}', start)) return true;
      if (!name.startsWith(token, start)) continue;
      final end = start + token.length;
      if (end == name.length) return true;
      final c = name.codeUnitAt(end);
      return !(c >= 65 && c <= 90 ||
          c >= 97 && c <= 122 ||
          c >= 48 && c <= 57 ||
          c == 95);
    }
    return false;
  }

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
