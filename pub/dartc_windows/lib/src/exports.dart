part of '../dartc_windows.dart';

/// The table in which programs find the functions of [library], called
/// [exports], by their names.
final class _Exports(final String? library, Iterable<String> exports) {
  static const _headerBytes = 40;
  final List<String> names = exports.toList()..sort();

  late final _texts = () {
    final out = ByteWriter(.little), at = <int>[];
    for (final name in [library!, ...names]) {
      at.add(out.length);
      out
        ..bytes(utf8.encode(name))
        ..u8(0);
    }
    return (bytes: out.finish(), at: at);
  }();

  int get bytes => names.isEmpty
      ? 0
      : _headerBytes + names.length * 10 + _texts.bytes.length;

  Uint8List table(int address, int Function(String) addressOf) {
    final count = names.length;
    if (count == 0) return Uint8List(0);
    final functions = address + _headerBytes;
    final pointers = functions + count * 4, ordinals = pointers + count * 4;
    final texts = ordinals + count * 2;
    final out = ByteWriter(.little)
      ..zeros(12)
      ..u32(texts)
      ..u32(1)
      ..u32(count)
      ..u32(count)
      ..u32(functions)
      ..u32(pointers)
      ..u32(ordinals);
    for (final name in names) {
      out.u32(addressOf(name));
    }
    for (final at in _texts.at.skip(1)) {
      out.u32(texts + at);
    }
    for (var i = 0; i < count; i++) {
      out.u16(i);
    }
    return (out..bytes(_texts.bytes)).finish();
  }
}
