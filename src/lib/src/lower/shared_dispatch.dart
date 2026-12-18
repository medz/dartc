import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'boxes.dart';
import 'dispatch.dart';
import 'loop_dispatch.dart';

/// One native transfer stub per sufficiently repeated residual selector.
final class SharedDispatch(
  final ObjectLayout _layout,
  Iterable<HirFunction> bodies,
  Map<HirFunction, HirFunction> aliases,
) {
  final _counts = <HirSelector, int>{};
  final _stubs = <HirSelector, String>{};
  final pending = <LirFunction>[];
  final _excluded = <HirBlock>{};

  this {
    final repeatingCallees = latchCallees(bodies, aliases);
    for (final function in bodies) {
      Set<HirBlock>? cycles;
      void record(HirBlock block, HirVirtualCall call) {
        if (repeatingCallees.contains(function) ||
            (cycles ??= cyclicBlocks(function)).contains(block)) {
          _excluded.add(block);
          return;
        }
        _counts.update(call.selector, (old) => old + 1, ifAbsent: () => 1);
      }

      for (final block in function.blocks) {
        for (final instruction in block.instructions) {
          if (instruction case final HirVirtualCall call) record(block, call);
        }
        if (block.terminator case HirInvoke(call: final HirVirtualCall call)) {
          record(block, call);
        }
      }
    }
  }

  void release(HirFunction function) => _excluded.removeAll(function.blocks);

  Call? call(
    HirBlock block,
    HirSelector selector,
    LirSignature signature,
    List<LirValue> values,
  ) {
    // A site repeats at least four instructions. Four sites pay for the stub
    // even when the row displacement and tagged receiver require extra work.
    if (_excluded.contains(block) || _counts[selector]! < 4) return null;
    final name = _stubs.putIfAbsent(selector, () {
      final stub = _make(selector, signature);
      pending.add(stub);
      return stub.name;
    });
    return Call(name, signature, values);
  }

  LirFunction _make(HirSelector selector, LirSignature signature) {
    final entry = LirBlock(signature.parameters);
    final blocks = [entry];
    final mayBeInteger = _layout.canReceive(selector);
    final (ready, number) = BoxLowering(
      _layout,
      blocks.add,
    ).classNumber(entry, entry.parameters.first, mayBeInteger: mayBeInteger);
    final address = _layout.lookUp(ready, selector, number);
    final value = ready.add(CallIndirect(address, signature, entry.parameters));
    ready.end(Return(signature.result == null ? null : value));
    final integers = _layout.module.integers;
    return LirFunction(
      '.dispatchStub.${_stubs.length}',
      signature,
      blocks,
      dispatchStub: (
        table: dispatchSymbol,
        row: _layout.rowOf(selector),
        smallIntegerClass: mayBeInteger && integers != null
            ? _layout.numberOf(integers)!
            : null,
      ),
    );
  }
}
