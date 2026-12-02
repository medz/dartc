import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'host.dart';
import 'lzma2.dart';
import 'memory.dart';

const _invalid = FormatException('Invalid dartc resource.');
typedef _Block = ({int input, int end, int output, int limit});

(int, int) _lengths(Uint8List wire) {
  if (wire.length < 64 || ascii.decode(wire.sublist(0, 8)) != 'DARTCZ03') {
    throw const FormatException('Unknown dartc resource format.');
  }
  final fields = ByteData.sublistView(wire);
  final end = fields.getUint64(wire.length - 8) >>> 3;
  final size = fields.getInt64(8, .little);
  if (end <= 16 || end > wire.length - 9 || size < 64 || size & 63 != 0) {
    throw _invalid;
  }
  return (end, size);
}

Uint8List _payload(Pointer<Uint8> pointer, int size) {
  final bytes = pointer.asTypedList(size);
  final length = ByteData.sublistView(bytes).getUint64(8, .little);
  return Uint8List.sublistView(bytes, 16, 16 + length);
}

/// Supplies the normalized resource to the installation linker.
T withResource<T>(
  Uint8List wire,
  T Function(Uint8List) use, {
  Decoder decode = lzDecode,
}) {
  final (end, size) = _lengths(wire);
  final scratch = (wire.length + size + 7) & ~7;
  final memory = allocateBytes(scratch + decoderWorkspaceBytes);
  if (memory == nullptr) throw OutOfMemoryError();
  try {
    memory.asTypedList(wire.length).setAll(0, wire);
    final raw = memory + wire.length;
    if (decode(
          memory.address + 16,
          memory.address + end,
          raw.address,
          raw.address + size,
          memory.address + scratch,
        ) !=
        1) {
      throw _invalid;
    }
    return use(_payload(raw, size));
  } finally {
    freeBytes(memory);
  }
}

/// A dictionary reset starts a stream which can be decoded independently.
List<_Block> _blocks(Uint8List wire, int end, int size) {
  final blocks = <_Block>[];
  var at = 16, input = at, output = 0, written = 0;
  while (at < end) {
    final tag = wire[at++];
    if (tag == 0) {
      if (at != end || written != size) throw _invalid;
      blocks.add((input: input, end: at - 1, output: output, limit: written));
      return blocks;
    }
    if ((tag == 1 || tag >= 224) &&
        blocks.length < 2 &&
        written >= size * (blocks.length + 1) ~/ 3) {
      blocks.add((input: input, end: at - 1, output: output, limit: written));
      input = at - 1;
      output = written;
    }
    if (at + 2 > end) throw _invalid;
    final n = (wire[at++] << 8) + wire[at++] + 1;
    if (tag < 128) {
      if (tag != 1 && tag != 2) throw _invalid;
      at += n;
      written += n;
    } else {
      if (at + 2 > end) throw _invalid;
      final packed = (wire[at++] << 8) + wire[at++] + 1;
      at += packed + (tag >= 192 ? 1 : 0);
      written += n + ((tag & 31) << 16);
    }
    if (at > end || written > size) throw _invalid;
  }
  throw _invalid;
}

Future<void> _decode(_Block block, String? path) => Isolate.run(() {
  final host = InstallHost(path),
      scratch = allocateBytes(decoderWorkspaceBytes);
  if (scratch == nullptr) throw OutOfMemoryError();
  try {
    if (host.decode(
          block.input,
          block.end,
          block.output,
          block.limit,
          scratch.address,
        ) !=
        1) {
      throw _invalid;
    }
  } finally {
    host.close();
    freeBytes(scratch);
  }
});

/// Workers share a destination with disjoint ranges. The resource is released
/// only once all workers and the consumer have finished using it.
Future<T> withPool<T, P>(
  Uint8List wire,
  InstallHost host,
  P Function() prepare,
  T Function(Uint8List, P) use,
) async {
  final (end, size) = _lengths(wire);
  final blocks = _blocks(wire, end, size);
  if (blocks.length == 1) {
    final plan = prepare();
    return withResource(wire, (pool) => use(pool, plan), decode: host.decode);
  }
  final memory = allocateBytes(wire.length + blocks.length + size);
  if (memory == nullptr) throw OutOfMemoryError();
  final raw = memory + wire.length + blocks.length;
  try {
    final ranges = <_Block>[];
    for (final (i, b) in blocks.indexed) {
      final input = memory + b.input + i, count = b.end - b.input;
      input.asTypedList(count).setRange(0, count, wire, b.input);
      (input + count).value = 0;
      ranges.add((
        input: input.address,
        end: input.address + count + 1,
        output: raw.address + b.output,
        limit: raw.address + b.limit,
      ));
    }
    late final P plan;
    await Future.wait<void>([
      for (final range in ranges) _decode(range, host.libraryPath),
      Future.sync(() {
        plan = prepare();
      }),
    ]);
    return use(_payload(raw, size), plan);
  } finally {
    freeBytes(memory);
  }
}
