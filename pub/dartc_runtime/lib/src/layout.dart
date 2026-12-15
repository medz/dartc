part of '../dartc_runtime.dart';

/// The shared 64-bit heap ABI. Offsets used for instruction operands and
/// trace plans are in bytes.
final class const HeapFormat() {
  final tagWidth = AccessWidth.word32;
  final reservationBytes = _reserve;
  static const _word = 8;
  final tag = 0;
  final count = 2 * _word;
  final payload = 3 * _word;

  /// Keep requests inside one growth unit, even for unbounded chains.
  int batchLength(int bytes) => bytes > _chunk ? 1 : _chunk ~/ bytes;

  /// Keep a proven finite group inside the smallest variable growth window.
  int groupLength(int bytes) => _minimumWindow ~/ bytes;

  int offsetOf(int field) => _word * (field + 1);

  /// Even an empty instance has room for a free-list link and limit.
  int allocationSize(int fields) => fields == 0 ? _minimum : offsetOf(fields);
}

const heapFormat = HeapFormat();

/// The low half of the header holds the tag. Each field takes a word.
/// Inline storage follows a type parameter and a count. [stride] is the
/// width of an element, or zero for fixed size.
final class HeapLayout(
  final int fields,
  final List<int> references, {
  final int stride = 0,
  final WeakFields? weak,
}) {
  List<int> get deferred => weak?.slots ?? const [];

  int get bytes =>
      stride == 0 ? heapFormat.allocationSize(fields) : heapFormat.payload;

  /// Start with the size and the strong offsets, ready for the inner loop.
  /// Keep the variable part out of programs with only fixed-size classes.
  static Uint8List encode(Map<int, HeapLayout> classes) {
    final tags = classes.keys.fold(0, (n, tag) => tag < n ? n : tag + 1);
    final words = List<int>.filled(tags, 0, growable: true);
    final dynamic = classes.values.any(
      (c) => c.stride != 0 || c.deferred.isNotEmpty,
    );
    final shapes = <String, int>{};
    for (final MapEntry(key: tag, value: layout) in classes.entries) {
      final record = [
        layout.bytes,
        layout.references.length,
        ...layout.references.map(heapFormat.offsetOf),
        if (dynamic) ...[
          layout.stride,
          layout.deferred.length,
          ...layout.deferred.map(heapFormat.offsetOf),
        ],
      ];
      final key = String.fromCharCodes(
        Uint32List.fromList(record).buffer.asUint8List(),
      );
      words[tag] = shapes.putIfAbsent(key, () {
        final start = words.length * 4;
        words.addAll(record);
        return start;
      });
    }
    return Uint32List.fromList(words).buffer.asUint8List();
  }
}

const _lastFixed = 64;

/// A small fixed allocation can initialize its payload in a straight line.
/// Emit one entry per used width up to eight words, all sharing the same miss.
final fixedAllocations = <int, Declaration>{
  for (var n = _minimum; n <= _lastFixed; n += 8)
    n: (library: allocateObject.library, name: 'allocate$n'),
};

/// A known number of references also gives an exact width. Share the
/// initializer between call sites, including the count at the array head.
final referenceAllocations = <int, Declaration>{
  for (var n = 0; heapFormat.payload + 8 * n <= _lastFixed; n++)
    n: (library: allocateObject.library, name: 'references$n'),
};

/// Variable-width objects need a size index when grants survive an allocation.
/// The linker and the generated services use the same storage decision.
final class const HeapStorage._(
  final int bytes, {
  final bool indexed = false,
  final bool _rootless = false,
}) {
  factory(
    Iterable<HeapLayout> layouts, {
    required bool everyAllocation,
    FrameUses? frames,
    HeapRoots roots = const HeapRoots(),
  }) {
    // A complete set of empty safepoints and no other root sources
    // leave one free run spanning the entire committed extent.
    if (!everyAllocation &&
        frames != null &&
        !frames._saves &&
        !frames._slots &&
        roots.globals == null &&
        roots.suspended == null &&
        !roots.untyped &&
        !layouts.any((c) => c.weak != null)) {
      return const HeapStorage._(youngGrant + 8, rootless: true);
    }
    if (!everyAllocation && layouts.any((c) => c.stride != 0)) {
      return const HeapStorage._(heapStateBytes, indexed: true);
    }
    if (layouts.any((c) => c.weak?.native != null)) {
      return const HeapStorage._(_releasing + 8);
    }
    if (layouts.any((c) => c.weak?.dartEvent == true)) {
      return const HeapStorage._(_deliveries + 8);
    }
    return ._(layouts.any((c) => c.weak != null) ? _waiting + 8 : _budget + 8);
  }
}
