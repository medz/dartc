part of '../dartc_runtime.dart';

/// The shared 64-bit heap ABI. Offsets used for instruction operands and
/// trace plans are in bytes.
final class const HeapFormat() {
  final tagWidth = AccessWidth.word;
  static const _word = 8;
  final tag = 0;
  final count = 2 * _word;
  final payload = 3 * _word;

  /// Keep requests inside one growth unit, even for unbounded chains.
  int batchLength(int bytes) => bytes > _chunk ? 1 : _chunk ~/ bytes;

  int offsetOf(int field) => _word * (field + 1);

  /// Two objects must never share a mark, including two empty instances.
  int allocationSize(int fields) => fields == 0 ? _granule : offsetOf(fields);
}

const heapFormat = HeapFormat();

/// The key and value of a property are both omitted from strong tracing.
/// Only the key can make the value reachable. A finalization token in Dart
/// remains an ordinary strong field of its registration.
final class WeakFields {
  new reference(int target) : slots = [target], native = null;
  new property(int key, int value) : slots = [key, value], native = null;
  new attachment({
    required int target,
    required int detach,
    required int owner,
    required int callback,
    required int token,
    required int charge,
  }) : slots = [target, detach, owner],
       native = (callback: callback, token: token, charge: charge);

  final List<int> slots;
  final ({int callback, int token, int charge})? native;
}

/// The first word holds a zero-extended 32-bit tag. Each field takes a word.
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
  for (var n = _granule; n <= _lastFixed; n += 8)
    n: (library: allocateObject.library, name: 'allocate$n'),
};
