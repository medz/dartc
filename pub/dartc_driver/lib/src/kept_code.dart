part of '../dartc_driver.dart';

/// The code of one function, and what has to be known of it to put a program
/// together.
final class _KeptCode({
  /// What it was made of, or null for one that C enters, which also follows
  /// from how C does that.
  required final BuiltFunction? source,

  /// Its class tag if something starts it, and the tags of what it starts.
  required final int? startedAs,
  required final Map<Declaration, int> starts,

  /// The references in its activation, if something starts it.
  required final InstanceEdges? activation,

  /// The functions whose calls can end it.
  required final List<Declaration?> last,
  required final List<Declaration> callees,
  required final Set<BindingWord> words,
  required final List<HeapShape> shapes,
  required final TableOp<Object>? table,
  required final bool entersC,
}) {
  /// The code, until it is [packed].
  List<Fragment>? _made;
  PackedCode? _packed;

  /// The file that has it instead, and where.
  ({_CodeFile file, int start, int end, List<Object> lines})? _stored;

  set code(List<Fragment> code) => _made = code;
  List<Fragment> get code =>
      _made ?? Fragment.unpackAll(packed, open: _openLine);

  /// The code in few bytes, which takes the place of the other.
  PackedCode get packed {
    if (_stored case (:final file, :final start, :final end, :final lines)?) {
      return (bytes: file.read(start, end), lines: lines);
    }
    final packed = _packed ??= Fragment.packAll(_made!, pack: _packLine);
    _made = null;
    return packed;
  }

  bool hasSameCode(_KeptCode other) {
    if (identical(this, other)) return true;
    if (table != null || other.table != null) return false;
    final a = packed, b = other.packed;
    return a.bytes.length == b.bytes.length &&
        a.lines.length == b.lines.length &&
        sameValues(a.bytes, b.bytes) &&
        sameValues(a.lines, b.lines);
  }

  // Most are only a line of a function.
  static PackedLine _packLine(Object line) {
    final SourceLine(line: number, :function, :within, :others) =
        line as SourceLine;
    if (function == null || within != null || others.isNotEmpty) {
      return (line, 0);
    }
    return (
      function,
      number << 2 | (line.keepsFrame ? 2 : 0) | (line.isNoted ? 1 : 0),
    );
  }

  static Object _openLine(PackedLine line) {
    final (shared, number) = line;
    if (shared is! Declaration) return shared;
    return SourceLine(
      number >> 2,
      function: shared,
      keepsFrame: number & 2 != 0,
      isNoted: number.isOdd,
    );
  }

  late final List<String> imports;
}

/// The code of functions in a file, of which one program needs little.
final class _CodeFile(var String _path) {
  Uint8List? _all;

  /// Writes all of [kept] to a new file at [path], where it then is.
  static _CodeFile write(String path, Iterable<_KeptCode> kept) {
    final file = _CodeFile(path), bytes = BytesBuilder(copy: false);
    final output = File(path).openSync(mode: .write);
    try {
      var at = 0;
      for (final own in kept) {
        final (bytes: code, :lines) = own.packed;
        bytes.add(code);
        own._stored = (
          file: file,
          start: at,
          end: at += code.length,
          lines: lines,
        );
        own._packed = null;
        if (bytes.length > 1 << 20) output.writeFromSync(bytes.takeBytes());
      }
      output.writeFromSync(bytes.takeBytes());
    } finally {
      output.closeSync();
    }
    return file;
  }

  void delete() => File(_path).deleteSync();

  /// Runs [use], which reads most of this.
  T whole<T>(T Function() use) {
    _all = File(_path).readAsBytesSync();
    try {
      return use();
    } finally {
      _all = null;
    }
  }

  Uint8List read(int start, int end) {
    if (_all case final all?) return .sublistView(all, start, end);
    final file = File(_path).openSync();
    try {
      file.setPositionSync(start);
      return file.readSync(end - start);
    } finally {
      file.closeSync();
    }
  }
}

/// The addresses of the symbols of a program, and a number for each.
final class _Addresses(final Map<String, int> _numbers, final Int64List _all)
    extends UnmodifiableMapBase<String, int> {
  factory of(Map<String, int> addresses) {
    final numbers = <String, int>{};
    for (final symbol in addresses.keys) {
      numbers[symbol] = numbers.length;
    }
    return _Addresses(numbers, .fromList([...addresses.values]));
  }

  int? numberOf(String symbol) => _numbers[symbol];

  @override
  int? operator [](Object? key) => switch (_numbers[key]) {
    final number? => _all[number],
    null => null,
  };

  @override
  Iterable<String> get keys => _numbers.keys;
}

/// Where something in one part of a program names a symbol, and the number of
/// that. Nothing else can change that has none.
final class _References(final Int64List _places, final Int32List _targets) {
  factory of(Iterable<(int, String)> all, _Addresses addresses) {
    final places = <int>[], targets = <int>[];
    for (final (place, symbol) in all) {
      places.add(place);
      targets.add(addresses.numberOf(symbol) ?? -1);
    }
    return _References(.fromList(places), .fromList(targets));
  }

  /// Calls [change] with each place that has one of [symbols], which have these
  /// numbers, and how many others are before it.
  void forEach(
    Map<int, String> symbols,
    void Function(int place, String symbol, int i) change,
  ) {
    for (var i = 0; i < _targets.length; i++) {
      if (symbols[_targets[i]] case final symbol?) {
        change(_places[i], symbol, i);
      }
    }
  }
}

/// All places in a linked program that name others. There are a million in a
/// large one, so nothing here is an object of its own.
final class _Sites._(
  final _Addresses addresses,
  final _References inText,

  /// The kind and addend of each in the text.
  final Uint8List _kinds,
  final Int32List addends,

  /// How far behind a symbol the page is that an instruction of ARM64 takes, if
  /// it is not that of the symbol.
  final Map<int, int> pages,

  /// The distances in the constants, and from which address each is.
  final _References inConstants,
  final Int64List bases,

  /// The addresses in objects and variables.
  final _References inObjects,
) {
  factory(LinkedImage image) {
    final (:object, :places, addresses: all) = image;
    final addresses = _Addresses.of(all);
    final text = object.text.relocations;
    final differences = object.constants.differences;
    return _Sites._(
      addresses,
      .of(text.map((r) => (r.offset, r.symbol)), addresses),
      .fromList([for (final r in text) r.kind.index]),
      .fromList([for (final r in text) r.addend]),
      {
        for (final Relocation(:offset, :kind) in text)
          if (kind == .pageOffset12)
            if (object.text.pageAddend(offset) case final page && != 0)
              offset: page,
      },
      .of(differences.map((d) => (d.offset, d.target)), addresses),
      .fromList([for (final d in differences) all[d.base]!]),
      .of([
        for (final (section, place) in [
          (object.readOnly, places.objects),
          (object.data, places.data),
        ])
          for (final MapEntry(:key, :value) in section.pointers.entries)
            (place.address + key, value),
      ], addresses),
    );
  }

  RelocationKind kindOf(int i) => RelocationKind.values[_kinds[i]];
}
