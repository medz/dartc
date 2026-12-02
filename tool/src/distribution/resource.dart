import 'dart:collection';
import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart' show placesSymbol;
import 'package:dartc_compiler/native.dart';

/// The shared method bodies and their offsets in the runtime's address space.
final class MethodBodies(final Uint8List bytes, final List<int> offsets) {
  /// Stores the block directories apart from their instructions. At startup the
  /// native loader reconstructs the directory for constant-time block lookup.
  (Uint8List, Uint8List) storage() {
    final directory = BytesBuilder()..unsigned(offsets.length);
    final instructions = BytesBuilder(copy: false);
    final data = ByteData.sublistView(bytes);
    int field(int offset) => data.getUint32(offset, .little);
    for (var i = 0; i < offsets.length; i++) {
      final start = offsets[i];
      final end = i + 1 == offsets.length ? bytes.length : offsets[i + 1];
      final count = field(start + 4);
      final code = start + field(start + 20);
      directory
        ..unsigned(field(start))
        ..unsigned(count)
        ..unsigned(field(start + 8))
        ..unsigned(field(start + 12))
        ..unsigned(field(start + 24))
        ..unsigned(end - code);
      var pc = 0, register = 0;
      for (var block = 1; block < count; block++) {
        final at = start + 28 + 8 * block;
        final nextPc = field(at), nextRegister = field(at + 4);
        directory
          ..unsigned(nextPc - pc)
          ..unsigned(nextRegister - register);
        pc = nextPc;
        register = nextRegister;
      }
      instructions.add(Uint8List.sublistView(bytes, code, end));
    }
    return (directory.takeBytes(), instructions.takeBytes());
  }
}

/// Native code and the target-specific prefix of its cold method table.
final class ShareableImage(
  final Target target,
  final EmittedCode code,
  final Uint8List methodHeader,
);

/// Symbol numbers and the location of this host's fixups in the shared pool.
typedef ResourceHost = ({List<String> symbols, int refsOffset, int refsLength});

/// The complete resource shared by the native compilers in a release.
final class CompilerResource(
  final Uint8List pool,
  final int records,
  final Map<Target, ResourceHost> hosts,
) {
  static CompilerResource pack(
    Iterable<ShareableImage> images,
    MethodBodies methods,
  ) {
    final pool = _Records();
    final (directory, instructions) = methods.storage();
    final recipes = <Target, _Recipe>{};
    for (final image in images) {
      final recipe = _Recipe(pool, directory, instructions, image.methodHeader);
      recipes[image.target] = recipe..encode(image.code);
    }
    final hosts = <Target, ResourceHost>{};
    for (final MapEntry(key: host, value: recipe) in recipes.entries) {
      final bytes = recipe.bytes.takeBytes();
      final record = pool.add(bytes);
      hosts[host] = (
        symbols: recipe.symbols.keys.toList(),
        refsOffset: record.offset,
        refsLength: bytes.length,
      );
    }
    return CompilerResource(pool.bytes.takeBytes(), pool.records.length, hosts);
  }
}

extension on BytesBuilder {
  void unsigned(int value) {
    while (value >= 128) {
      addByte((value & 127) | 128);
      value >>>= 7;
    }
    addByte(value);
  }
}

typedef _Record = ({int id, int offset});

final class _Records() {
  final bytes = BytesBuilder(copy: false);
  final records = LinkedHashMap<Uint8List, _Record>(
    equals: _sameBytes,
    hashCode: Object.hashAll,
  );

  _Record add(Uint8List data) => records.putIfAbsent(data, () {
    final prefix = BytesBuilder()..unsigned(data.length);
    bytes.add(prefix.takeBytes());
    final offset = bytes.length;
    bytes.add(data);
    return (id: records.length, offset: offset);
  });

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

enum _Row() { object, data, table, pieces, methods }

final class _Recipe(
  final _Records pool,
  final Uint8List methodDirectory,
  final Uint8List instructions,
  final Uint8List methodHeader,
) {
  final bytes = BytesBuilder();
  final symbols = <String, int>{};

  int symbol(String name) => symbols.putIfAbsent(name, () => symbols.length);
  void record(Uint8List data) => bytes.unsigned(pool.add(data).id);

  void encode(EmittedCode code) {
    for (final MapEntry(key: name, value: object) in code.objects.entries) {
      bytes
        ..unsigned(_Row.object.index)
        ..unsigned(symbol(name));
      record(object.bytes);
      bytes
        ..unsigned(object.writable ? 1 : 0)
        ..unsigned(object.references.length);
      var previous = 0;
      for (final at in object.references.keys.toList()..sort()) {
        final addend = object.addends[at] ?? 0;
        bytes
          ..unsigned(at - previous)
          ..unsigned(symbol(object.references[at]!))
          ..unsigned((addend << 1) ^ (addend >> 63));
        previous = at;
      }
    }
    for (final MapEntry(key: name, value: data) in code.constants.entries) {
      _constant(name, data);
    }
    for (final MapEntry(key: name, value: entries) in code.tables.entries) {
      bytes
        ..unsigned(_Row.table.index)
        ..unsigned(symbol(name))
        ..unsigned(entries.length);
      for (final entry in entries) {
        bytes.unsigned(symbol(entry));
      }
    }
  }

  void _constant(String name, Uint8List data) {
    if (name == '.coldEngine') {
      bytes
        ..unsigned(_Row.methods.index)
        ..unsigned(symbol(name));
      record(methodHeader);
      record(methodDirectory);
      record(instructions);
    } else if (name == placesSymbol) {
      final end = _sourceIndexBytes(data);
      bytes
        ..unsigned(_Row.pieces.index)
        ..unsigned(symbol(name))
        ..unsigned(2);
      record(Uint8List.sublistView(data, 0, end));
      record(Uint8List.sublistView(data, end));
    } else {
      bytes
        ..unsigned(_Row.data.index)
        ..unsigned(symbol(name));
      record(data);
      bytes
        ..unsigned(0)
        ..unsigned(0);
    }
  }

  /// The page index and call runs precede the host-independent source frames.
  static int _sourceIndexBytes(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    int word(int offset) => data.getUint32(offset, .little);
    final runs = 8 + 4 * word(0);
    final deltas = runs + 8 * (word(runs - 4) + 1);
    return deltas + ((word(deltas - 4) + 3) & ~3);
  }
}
