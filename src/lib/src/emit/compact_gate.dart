import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'stack_maps.dart' show StackMap;
import 'allocate.dart';
import 'machine.dart';
import 'entry_layout.dart';
import 'arm64/machine.dart';
import 'arm64/assembler.dart' as arm;
import 'x64/machine.dart';
import 'x64/assembler.dart' as x64;

import 'package:dartc_compiler/native.dart';

const gateName = '.cold.enter',
    unpackName = '.cold.unpack',
    byId = '.cold.signatureById',
    shapes = '.cold.shapes';
final unpackSignature = LirSignature([.i64, .ptr, .ptr, .ptr, .ptr]);
final runSignature = LirSignature([.i64, .i64], .i64);

typedef ColdImageSignatures = ({
  String symbol,
  Uint8List bytes,
  List<LirSignature> signatures,
});

final class ColdEntries(
  final LirModule original,
  final Map<String, int> ids,
  final String run, {
  required final ColdImageSignatures image,
}) implements EntryLayout {
  @override
  bool contains(String function) => ids.containsKey(function);
  late final signatures = {
    for (final f in original.functions)
      if (ids.containsKey(f.name)) ids[f.name]!: f.signature,
  };
  late final int arity = signatures.values
      .map((s) => s.parameters.length)
      .fold(0, math.max);
  late final int references = signatures.values
      .map((s) => s.parameters.where((v) => v == LirType.ref).length)
      .fold(0, math.max);
  // GP/FP banks, source ordinal, a dense argument vector and a GC root bank.
  int get savedId => 128;
  int get words => 136;
  int get roots => words + 8 * arity;
  int get frameBytes => (roots + 8 * references + 15) & ~15;
  int get rootBankWordOffset => -16;
  @override
  LirModule module(Target target) {
    final unique = <LirSignature, int>{}, records = <int>[];
    final gp = target.architecture == Architecture.arm64 ? 8 : 6;
    final source = image;
    final offsets = Uint32List(source.signatures.length);
    final header = ByteData.sublistView(source.bytes);
    for (final MapEntry(key: id, value: sig) in signatures.entries) {
      final body = header.getUint32(16 + 4 * id, Endian.little);
      final key = header.getUint32(body + 24, Endian.little);
      if (source.signatures[key] != sig) {
        throw StateError('Cold entry $id has a different ABI.');
      }
      offsets[key] = unique.putIfAbsent(sig, () {
        final at = records.length;
        int words = 0, floats = 0, stack = 0;
        records.add(sig.parameters.length);
        for (final type in sig.parameters) {
          final fp = type == LirType.f64, reg = fp ? floats++ : words++;
          final spill = reg >= (fp ? 8 : gp),
              index = spill ? stack++ : (fp ? 8 + reg : reg);
          records.add(
            index * 4 + (spill ? 2 : 0) + (type == LirType.ref ? 1 : 0),
          );
        }
        return at * 4;
      });
    }
    return LirModule(
      functions: [...original.functions, unpack(references, source.symbol)],
      externals: original.externals,
      data: [
        ...original.data,
        LirData(byId, offsets.buffer.asUint8List()),
        LirData(shapes, Uint32List.fromList(records).buffer.asUint8List()),
      ],
      statics: original.statics,
      tables: original.tables,
      exports: original.exports,
      entries: original.entries,
    );
  }

  /// Each managed function keeps a unique native address, with its ordinal
  /// recoverable directly from the entry region's start and fixed stride.
  @override
  Uint8List appendEntries(
    Uint8List hot,
    Map<String, int> functions,
    Target target,
  ) {
    final arm = target.architecture == Architecture.arm64;
    final stride = arm ? 8 : 12;
    final text = Uint8List(hot.length + ids.length * stride)..setAll(0, hot);
    final words = ByteData.sublistView(text), gateway = functions[gateName]!;
    for (final MapEntry(key: name, value: id) in ids.entries) {
      final at = hot.length + id * stride;
      functions[name] = at;
      if (arm) {
        final delta = gateway - at - 4;
        if (delta < -(1 << 27) || delta >= (1 << 27)) {
          throw StateError('Cold gateway exceeds branch range.');
        }
        // Wide tables recover the ordinal from the entry PC in the gateway.
        // Both forms retain the same eight-byte stride and native addresses.
        final ordinal = ids.length > 65536 ? 0x10000010 : 0x52800010 | (id << 5);
        words.setUint32(at, ordinal, Endian.little);
        words.setUint32(
          at + 4,
          0x14000000 | ((delta ~/ 4) & 0x3ffffff),
          Endian.little,
        );
      } else {
        text.setAll(at, [0x41, 0xba]);
        words.setUint32(at + 2, id, Endian.little);
        text[at + 6] = 0xe9;
        words.setInt32(at + 7, gateway - at - 11, Endian.little);
        text[at + 11] = 0x90;
      }
    }
    return text;
  }

  @override
  void emitGateway(Machine m, List<StackMap> maps, Map<String, int> symbols) {
    symbols[gateName] = m.offset;
    final gpr = m.registers.arguments[RegisterBank.word]!,
        fp = m.registers.arguments[RegisterBank.float]!;
    final ordinal = InRegister(RegisterBank.word, m is Arm64Machine ? 9 : 0);
    if (m is Arm64Machine && ids.length>65536) {
      m.assembler..address(17,ids.keys.first)..sub(9,16,17)..lsrImmediate(9,9,3);
    } else {
    m.copy(InRegister(RegisterBank.word, m is Arm64Machine ? 16 : 10), ordinal);
    }

    final needsCheck =
        frameBytes > littleFrame ||
        original.functions.any((f) => ids.containsKey(f.name) && f.checksStack);
    m.enter(
      frameBytes,
      checksStack: needsCheck,
      onCheck: () => maps.add(StackMap(m.offset, [])),
    );
    m.accessAll(
      [for (final reg in gpr) InRegister(RegisterBank.word, reg)],
      0,
      store: true,
    );
    m.accessAll(
      [for (final reg in fp) InRegister(RegisterBank.float, reg)],
      64,
      store: true,
    );
    m.access(ordinal, savedId, fromFrame: false, store: true);
    void prepare(int arg, int offset, {bool fromFrame = false}) =>
        _address(m, gpr[arg], offset, fromFrame: fromFrame);

    void id() => m.access(
      InRegister(RegisterBank.word, gpr[0]),
      savedId,
      fromFrame: false,
      store: false,
    );
    id();
    prepare(1, 0);
    prepare(2, 16, fromFrame: true);
    prepare(3, words);
    prepare(4, roots);
    m.call(unpackName, unpackSignature);
    // Unpacking has no call, allocation, stack check or exception edge.
    id();
    m.access(
      InRegister(RegisterBank.word, m is Arm64Machine ? 29 : 5),
      savedId,
      fromFrame: false,
      store: true,
    );
    prepare(1, words);
    prepare(2, roots);
    m.access(
      InRegister(RegisterBank.word, gpr[2]),
      words + rootBankWordOffset,
      fromFrame: false,
      store: true,
    );
    m.call(run, runSignature);
    maps.add(
      StackMap(m.offset, [
        for (int i = 0; i < references; i++) roots - frameBytes + i * 8,
      ]),
    );
    if (m is Arm64Machine) {
      m.assembler.bitsToFloat(0, 0);
    } else {
      (m as X64Machine).assembler.bitsToFloat(0, 0);
    }
    m.leave(hasFrame: true);
  }

  void _address(Machine m, int r, int offset, {bool fromFrame = false}) {
    if (m is Arm64Machine) {
      final a = m.assembler,
          base = fromFrame
              ? arm.Arm64Assembler.frame
              : arm.Arm64Assembler.stack;
      if (offset <= 4095) {
        a.addImmediate(r, base, offset);
      } else {
        a.addImmediate(r, base, 0);
        a.constant(17, offset);
        a.add(r, r, 17);
      }
    } else {
      final a = (m as X64Machine).assembler;
      a.lea(
        r,
        x64.Memory(
          fromFrame ? x64.X64Assembler.rbp : x64.X64Assembler.rsp,
          offset: offset,
        ),
      );
    }
  }
}

LirFunction unpack(int rootsCount, String codeImage) {
  final e = LirBlock(unpackSignature.parameters),
      zero = LirBlock([.i64]),
      clear = LirBlock();
  final start = LirBlock(), loop = LirBlock([.i64, .i64]), read = LirBlock();
  final takeStack = LirBlock(),
      takeRegister = LirBlock(),
      store = LirBlock([.i64]);
  final root = LirBlock(), advance = LirBlock([.i64]), end = LirBlock();
  final [id, regs, stack, words, roots] = e.parameters;
  LirValue k(LirBlock b, int x) => b.add(ConstInt(x));
  LirValue op(LirBlock b, IntOp o, LirValue a, LirValue v) =>
      b.add(IntBinary(o, a, v));
  LirValue sh(LirBlock b, LirValue v, int n) => op(b, IntOp.shl, v, k(b, n));
  void go(LirBlock b, LirBlock d, [List<LirValue> args = const []]) =>
      b.end(Jump(LirEdge(d, args)));
  void choice(LirBlock b, LirValue v, LirBlock a, LirBlock z) =>
      b.end(Branch(v, LirEdge(a), LirEdge(z)));
  go(e, zero, [k(e, 0)]);
  final zi = zero.parameters.single;
  choice(zero, zero.add(Compare(.ult, zi, k(zero, rootsCount))), clear, start);
  clear.add(Store(.i64, roots, k(clear, 0), index: sh(clear, zi, 3)));
  go(clear, zero, [op(clear, IntOp.add, zi, k(clear, 1))]);
  final LirValue key;
  {
    final image = start.add(SymbolAddress(codeImage));
    final body = start.add(
      Load(.u32, image, offset: 16, index: sh(start, id, 2)),
    );
    key = start.add(Load(.u32, start.add(PtrAdd(image, body)), offset: 24));
  }
  final offs = start.add(
    Load(.u32, start.add(SymbolAddress(byId)), index: sh(start, key, 2)),
  );
  final shape = start.add(PtrAdd(start.add(SymbolAddress(shapes)), offs));
  final n = start.add(Load(.u32, shape));
  go(start, loop, [k(start, 0), k(start, 0)]);
  final [i, ri] = loop.parameters;
  choice(loop, loop.add(Compare(.ult, i, n)), read, end);
  final spec = read.add(Load(.u32, shape, offset: 4, index: sh(read, i, 2)));
  final src = sh(read, op(read, IntOp.shr, spec, k(read, 2)), 3);
  choice(read, op(read, IntOp.and, spec, k(read, 2)), takeStack, takeRegister);
  go(takeStack, store, [takeStack.add(Load(.i64, stack, index: src))]);
  go(takeRegister, store, [takeRegister.add(Load(.i64, regs, index: src))]);
  final val = store.parameters.single;
  store.add(Store(.i64, words, val, index: sh(store, i, 3)));
  store.end(
    Branch(
      op(store, IntOp.and, spec, k(store, 1)),
      LirEdge(root),
      LirEdge(advance, [ri]),
    ),
  );
  root.add(Store(.i64, roots, val, index: sh(root, ri, 3)));
  go(root, advance, [op(root, IntOp.add, ri, k(root, 1))]);
  go(advance, loop, [
    op(advance, IntOp.add, i, k(advance, 1)),
    advance.parameters.single,
  ]);
  end.end(Return());
  return LirFunction(unpackName, unpackSignature, [
    e,
    zero,
    clear,
    start,
    loop,
    read,
    takeStack,
    takeRegister,
    store,
    root,
    advance,
    end,
  ]);
}
