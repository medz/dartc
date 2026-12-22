part of '../dartc_windows.dart';

const _loadingSymbol = 'windows.loading';

/// What the loader calls for a library: DllMain, which runs [finalizer] when
/// the library is unloaded or its process exits.
Fragment _loading(String finalizer) {
  const reason = X64Assembler.rdx;
  final done = CodeLabel();
  final a = X64Assembler()..binaryImmediate(.sub, X64Assembler.rsp, 40);
  final entered = a.offset;
  a
    ..extend32(reason, reason, signed: false)
    ..test(reason, reason)
    ..jumpIf(X64Condition.notEqual, done)
    ..call(finalizer)
    ..bind(done)
    ..constant(X64Assembler.rax, 1)
    ..binaryImmediate(.add, X64Assembler.rsp, 40)
    ..ret();
  final text = a.finish().text;
  return Fragment.assembled(
    _loadingSymbol,
    text,
    frames: [
      CodeFrame(0, text.bytes.length, [AllocateStep(entered, 40)]),
    ],
  );
}
