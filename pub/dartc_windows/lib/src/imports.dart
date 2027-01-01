part of '../dartc_windows.dart';

/// The tables from which the loader binds the functions of other libraries.
/// The slots that it fills are in the order of the libraries, each group with
/// a zero behind it.
final class _Imports(List<String> functions) {
  static const _entryBytes = 20;

  final _libraries = <String, List<String>>{};

  /// The number of the slot for each function.
  final numbers = <String, int>{};

  /// How many slots there are, with the zeros.
  late final int slots;

  this {
    for (final function in functions) {
      (_libraries[_provider(function).$1] ??= []).add(function);
    }
    var next = 0;
    for (final group in _libraries.values) {
      for (final function in group) {
        numbers[function] = next++;
      }
      next++;
    }
    slots = next;
  }

  late final _names = () {
    final out = ByteWriter(.little), at = <String, int>{};
    void add(String name) {
      out
        ..bytes(utf8.encode(name))
        ..u8(0)
        ..align(2);
    }

    for (final MapEntry(key: library, value: group) in _libraries.entries) {
      for (final function in group) {
        at[function] = out.length;
        out.u16(0);
        add(_provider(function).$2);
      }
      at[library] = out.length;
      add(library);
    }
    return (bytes: out.finish(), at: at);
  }();

  int get directoryBytes =>
      _libraries.isEmpty ? 0 : (_libraries.length + 1) * _entryBytes;

  /// The directory, the names of the functions in each slot and all names.
  int get bytes => directoryBytes + slots * 8 + _names.bytes.length;

  /// The words that are in the slots before the loader fills them.
  Uint8List lookup(int address) {
    final names = address + directoryBytes + slots * 8;
    final out = ByteWriter(.little);
    for (final group in _libraries.values) {
      for (final function in group) {
        out.u64(names + _names.at[function]!);
      }
      out.u64(0);
    }
    return out.finish();
  }

  /// The tables at [address] for slots at [slotsAt].
  Uint8List tables(int address, int slotsAt) {
    final words = address + directoryBytes, names = words + slots * 8;
    final out = ByteWriter(.little);
    for (final MapEntry(key: library, value: group) in _libraries.entries) {
      final first = numbers[group.first]! * 8;
      out
        ..u32(words + first)
        ..u32(0)
        ..u32(0)
        ..u32(names + _names.at[library]!)
        ..u32(slotsAt + first);
    }
    return (out
          ..zeros(_libraries.isEmpty ? 0 : _entryBytes)
          ..bytes(lookup(address))
          ..bytes(_names.bytes))
        .finish();
  }
}
