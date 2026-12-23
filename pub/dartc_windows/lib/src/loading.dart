part of '../dartc_windows.dart';

const _loadingSymbol = 'windows.loading';

/// What the loader calls for a library: DllMain, which runs [finalizer] when
/// the library is unloaded or its process exits.
Fragment _loading(String finalizer, CoffMachine machine) => switch (machine) {
  .x64 => _loadingOnX64(finalizer),
  .arm64 => _loadingOnArm64(finalizer),
};

Fragment _loadingOnArm64(String finalizer) {
  final done = CodeLabel();
  final a = Arm64Assembler()
    ..pushFrame()
    ..addSigned(29, 31, 0)
    // The upper half of a register does not belong to a value of 32 bits.
    ..lslImmediate(1, 1, 32)
    ..jumpIfZero(1, done, isZero: false)
    ..call(finalizer)
    ..bind(done)
    ..constant(0, 1)
    ..popFrame()
    ..ret();
  final text = a.finish().text;
  return Fragment.assembled(
    _loadingSymbol,
    text,
    frames: [
      CodeFrame(0, text.bytes.length, const [
        SaveStep(4, 29, second: 30, moved: 16),
        RecordStep(8, 0),
      ]),
    ],
  );
}

Fragment _loadingOnX64(String finalizer) {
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
