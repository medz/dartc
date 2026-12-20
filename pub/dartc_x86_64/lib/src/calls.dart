part of '../dartc_x86_64.dart';

extension on _Emitter {
  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    _moveAll([
      alloc.moveOf(site.address, const .inRegister(_ax)),
      for (final (value, r) in _arguments(site.arguments, signature))
        alloc.moveOf(value, .inRegister(r)),
    ]);
    a.callRegister(_ax);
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
