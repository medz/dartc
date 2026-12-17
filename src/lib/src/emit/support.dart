import 'package:dartc_compiler/lir.dart';

import 'unsupported.dart';

/// The calls that [block] makes.
Iterable<LirCall> callsOf(LirBlock block) => [
  ...block.instructions.whereType<LirCall>(),
  if (block.terminator case Invoke(:final call)) call,
];

/// Check each body in place, postponing only the possible forward throw.
final class Support() {
  String? _throwing;
  bool _canThrow = false;

  void check(LirFunction function) {
    if (function.name == throwSymbol) {
      _canThrow = function.signature == LirSignature([.ref, .ref]);
    }
    if (!_canThrow && _throwing == null) {
      for (final block in function.blocks) {
        if (block.terminator is Throw) {
          _throwing = function.name;
          break;
        }
      }
    }
  }

  void finish(List<LirExternal> externals) {
    for (final external in externals) {
      if (external.name == throwSymbol) {
        _canThrow = external.signature == LirSignature([.ref, .ref]);
      }
      if (external.readsObjects) continue;
      final LirSignature(:parameters, :result) = external.signature;
      if (result == .ref || parameters.contains(LirType.ref)) {
        throw EmitUnsupported(external.name, '${LirType.ref}');
      }
    }
    if (!_canThrow && _throwing != null) {
      throw EmitUnsupported(_throwing!, 'no function $throwSymbol');
    }
  }
}
