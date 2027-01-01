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
  /// The code, until it is [_packed].
  List<Fragment>? _made;
  PackedCode? _packed;

  set code(List<Fragment> code) => _made = code;
  List<Fragment> get code => _made ?? Fragment.unpackAll(_packed!);

  /// The code in few bytes, which takes the place of the other.
  PackedCode get packed {
    final packed = _packed ??= Fragment.packAll(_made!);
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

  late final List<String> imports;
}

/// The set of [all], which takes nothing if it is empty.
Set<T> _setOf<T>(Iterable<T> all) => all.isEmpty ? const {} : {...all};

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
