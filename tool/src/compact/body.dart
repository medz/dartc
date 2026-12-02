import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'bytes.dart';
import 'roots.dart';

/// Encodes one typed SSA function. Its local symbol table is re-bound by each host.
final class BodyEncoder(
  final LirFunction function,
  final int Function(String) symbol,
  final int Function(LirSignature) signature,
  final int Function(LirPlace?) place,
) {
  late final slots = {
    for (final b in function.blocks)
      for (final v in [...b.parameters, ...b.instructions])
        if (v.type != null) v: 0,
  };
  late final labels = {for (final (i, b) in function.blocks.indexed) b: i};
  late final roots = rootsAt(function, slots, labels);
  final sink = BytesBuilder(copy: false);
  int cursor = 0, maxArgs = 0, maxRoots = 0;
  int sourceBase = 0;

  void unsigned(int v) {
    while ((v & ~127) != 0) {
      sink.addByte(128 | (v & 127));
      v = v >>> 7;
    }
    sink.addByte(v);
  }

  void signed(int v) => unsigned((v << 1) ^ (v >> 63));
  void arg(LirValue v) => signed(cursor - slots[v]!);

  void _source(LirPlace? at) {
    final frame = place(at);
    if (frame == 0) {
      unsigned(0);
      return;
    }
    if (sourceBase == 0) sourceBase = frame;
    final delta = frame - sourceBase;
    unsigned(1 + ((delta << 1) ^ (delta >> 63)));
  }

  void _op(LirInstruction ins) {
    final op = switch (ins) {
      ConstInt() => 0,
      ConstFloat() => 1,
      ConstNull() => 2,
      SymbolAddress() => 3,
      StaticObject() => 4,
      PtrAdd() => 8,
      Call() => 9,
      CallIndirect() => 10,
      Alloc() => 11,
      Compare(:final left) when left.type == LirType.f64 => 12,
      IntBinary(:final op) => 16 + op.index,
      FloatBinary(:final op) => 28 + op.index,
      FloatUnary(:final op) => 32 + op.index,
      Compare(:final relation) => 34 + relation.index,
      Convert(:final op) => 44 + op.index,
      Load(:final width, :final index) =>
        52 + width.index + (index == null ? 0 : 11),
      Store(:final width, :final index) =>
        74 + width.index + (index == null ? 0 : 11),
      FrameAddress() || Resume() || Packed() => throw StateError(
        'Native-only instruction in ${function.name}.',
      ),
    };
    sink.addByte(op);
    switch (ins) {
      case ConstInt(:final value):
        signed(value);
      case ConstFloat(:final value):
        sink.add(
          (ByteData(
            8,
          )..setFloat64(0, value, Endian.little)).buffer.asUint8List(),
        );
      case SymbolAddress(:final symbol) || StaticObject(:final symbol):
        unsigned(this.symbol(symbol));
      case Call(:final symbol):
        unsigned(this.symbol(symbol));
        unsigned(signature(ins.signature));
      case CallIndirect():
        unsigned(signature(ins.signature));
      case Compare(:final relation) when op == 12:
        sink.addByte(relation.index);
      case Load(:final offset) || Store(:final offset):
        signed(offset);
      default:
        break;
    }
    for (final v in ins.inputs) {
      arg(v);
    }
    if (ins is LirCall) {
      _source(ins.place);
      final live = roots[ins]!;
      unsigned(live.length);
      var last = 0;
      for (final id in live) {
        unsigned(id - last);
        last = id;
      }
      if (live.length > maxRoots) maxRoots = live.length;
      final span = switch (ins) {
        Alloc() => 2,
        Call(:final arguments) ||
        CallIndirect(:final arguments) => arguments.length + 3,
      };
      if (span > maxArgs) maxArgs = span;
    }
  }

  void _block(LirBlock b, int number) {
    final n = b.parameters.length;
    unsigned(n);
    if (n > maxArgs) maxArgs = n;
    for (var i = 0; i < n; i += 4) {
      var packed = 0;
      for (var j = 0; j < 4 && i + j < n; j++) {
        packed |= b.parameters[i + j].type.index << (2 * j);
      }
      sink.addByte(packed);
    }
    cursor += n;
    for (final ins in b.instructions) {
      _op(ins);
      if (ins.type != null) cursor++;
    }
    final end = b.terminator!;
    sink.addByte(switch (end) {
      Jump() => 96,
      Branch() => 97,
      Return(:final value) => value == null ? 98 : 99,
      Throw() => 100,
      Invoke() => 101,
      Unreachable() => 102,
    });
    for (final v in end.inputs) {
      arg(v);
    }
    if (end case Invoke(:final call)) _op(call);
    for (final edge in end.edges) {
      signed(labels[edge.target]! - number);
      unsigned(edge.arguments.length);
      for (final v in edge.arguments) {
        arg(v);
      }
    }
  }

  Uint8List encode() {
    var id = 0;
    slots.updateAll((v, _) => id++);
    final directory = <int>[];
    for (final (i, b) in function.blocks.indexed) {
      directory.addAll([sink.length, cursor]);
      _block(b, i);
    }
    final out = BytesBuilder(copy: false)
      ..add(
        words([
          cursor,
          function.blocks.length,
          maxArgs,
          maxRoots,
          0,
          28 + directory.length * 4,
          signature(function.signature),
          ...directory,
        ]),
      )
      ..add(sink.takeBytes());
    return out.takeBytes();
  }
}
