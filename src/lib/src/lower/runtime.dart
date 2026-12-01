import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'system_calls.dart';

/// Bytes at the end of the stack for code that does not check it.
const _reservedBytes = 128 << 10;

/// The functions that code calls for throws and overflows, made of what
/// [module] supplies for them. Allocations call that of [module] itself.
List<LirFunction> runtimeFunctions(
  HirModule module,
  Map<HirCallable, String> symbols,
) => [
  if (module.remember case final remember?) _writeBarrier(symbols[remember]!),
  if (module.raise case final raise?)
    _forward(throwSymbol, LirSignature([.ref, .ref]), symbols[raise]!),
  if (module.stackOverflow case final overflow?)
    _forward(stackOverflowSymbol, LirSignature([]), symbols[overflow]!),
];

/// The common entry for a reference store's generation check.
const rememberSymbol = '.rememberStore';
final rememberSignature = LirSignature([.ref]);

LirFunction _writeBarrier(String remember) {
  // The collector stores the old and remembered bits in the flags word.
  const oldBit = 8, rememberedBit = 16;
  final block = LirBlock([.ref]), save = LirBlock(), done = LirBlock();
  final owner = block.parameters.single;
  final flags = block.add(Load(.u8, owner, offset: 4));
  final bits = block.add(
    IntBinary(.and, flags, block.add(ConstInt(oldBit | rememberedBit))),
  );
  final old = block.add(Compare(.eq, bits, block.add(ConstInt(oldBit))));
  block.end(Branch(old, LirEdge(save), LirEdge(done)));
  final address = save.add(Convert(.refToInt, owner));
  save
    ..add(Call(remember, LirSignature([.i64]), [address]))
    ..end(Jump(LirEdge(done)));
  done.end(Return());
  return LirFunction(rememberSymbol, rememberSignature, [block, save, done]);
}

/// What checks of the stack read.
LirStatic stackLimit() =>
    LirStatic(stackLimitSymbol, List.filled(8, 0), isolated: true);

/// Finds out how far the stack may reach.
void setStackLimit(LirBlock block, SystemCalls system) {
  final reserved = block.add(ConstInt(_reservedBytes));
  final start = system.stackStart(block);
  block.add(
    Store(
      .i64,
      block.add(StaticObject(stackLimitSymbol)),
      block.add(IntBinary(.add, start, reserved)),
    ),
  );
}

/// Calls [symbol], which never returns.
LirFunction _forward(String name, LirSignature signature, String symbol) {
  final block = LirBlock(signature.parameters);
  block
    ..add(Call(symbol, signature, block.parameters))
    ..end(Unreachable());
  return LirFunction(name, signature, [block]);
}
