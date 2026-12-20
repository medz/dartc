part of '../dartc_x86_64.dart';

extension on _Emitter {
  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    final (:target, :moves) = alloc.indirectMoves(site, _ax);
    _moveAll(moves);
    a.callRegister(target);
    _called(id, _result(signature));
    if (site.destination case final area?) {
      final offset = alloc.buffers[area]!;
      for (final (i, r) in alloc.registers.results(signature).indexed) {
        a.store(
          r >= _xmm ? r - _xmm : r,
          Memory(_sp, offset: offset + i * 8),
          float: r >= _xmm,
        );
      }
    }
  }
}
