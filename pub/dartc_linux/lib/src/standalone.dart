part of '../dartc_linux.dart';

// PC-relative references to the image itself and the private tables laid out
// by the final linker. No addresses in executable pages need to be rewritten.
const _imageBase = '.linux.base';
const _relative = '.linux.relative';
const _sealFrom = '.linux.sealFrom';
const _sealTo = '.linux.sealTo';

/// The kernel enters with a 16-byte aligned stack. Every pair is the offset
/// of a pointer slot and the offset of its referent from the load address.
/// Seal the relocated constants before exposing any of them to Dart.
TextSection _armEntry(
  String target,
  int count,
  bool seal,
  String? finalizer, {
  required bool raw,
}) {
  const sp = Arm64Assembler.stack;
  final a = Arm64Assembler();
  if (count != 0) {
    final next = a.label();
    a
      ..address(0, _imageBase)
      ..address(1, _relative)
      ..constant(2, count)
      ..bind(next)
      ..pair(3, 4, 1, 0, load: true, float: false)
      ..add(4, 0, 4)
      ..storeIndexed(4, 0, 3)
      ..addSigned(1, 1, 16)
      ..addSigned(2, 2, -1)
      ..jumpIfZero(2, next, isZero: false);
  }
  if (seal) {
    final ready = a.label();
    a
      ..address(0, _sealFrom)
      ..address(1, _sealTo)
      ..sub(1, 1, 0)
      ..constant(2, 1) // PROT_READ
      ..constant(8, _protect.arm64)
      ..supervisorCall()
      ..jumpIfZero(0, ready)
      ..breakpoint()
      ..bind(ready);
  }
  a.constant(Arm64Assembler.frame, 0);
  if (raw) {
    // The initial stack still belongs to the caller. x0 holds rtld_fini.
    if (finalizer == null) {
      a.constant(0, 0);
    } else {
      a.address(0, finalizer);
    }
    a
      ..constant(30, 0)
      ..tailCall(target);
    return a.finish().text;
  }
  a
    ..load(0, sp, 0)
    ..addSigned(1, sp, 8)
    ..call(target);
  if (finalizer != null) {
    // There is no loader to run DT_FINI. x19 survives the final call.
    a
      ..mov(19, 0)
      ..call(finalizer)
      ..mov(0, 19);
  }
  a
    ..constant(8, _exitGroup.arm64)
    ..supervisorCall()
    ..breakpoint();
  return a.finish().text;
}

TextSection _x64Entry(
  String target,
  int count,
  bool seal,
  String? finalizer, {
  required bool raw,
}) {
  const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
  const sp = X64Assembler.rsp, fp = X64Assembler.rbp;
  const di = X64Assembler.rdi, si = X64Assembler.rsi;
  final a = X64Assembler();
  if (count != 0) {
    final next = a.label();
    a
      ..lea(dx, Memory.relative(_imageBase))
      ..lea(si, Memory.relative(_relative))
      ..constant(cx, count)
      ..bind(next)
      ..load(ax, Memory(si))
      ..load(di, Memory(si, offset: 8))
      ..binary(.add, di, dx)
      ..store(di, Memory(dx, index: ax))
      ..binaryImmediate(.add, si, 16)
      ..binaryImmediate(.sub, cx, 1)
      ..jumpIf(.notEqual, next);
  }
  if (seal) {
    final ready = a.label();
    a
      ..lea(di, Memory.relative(_sealFrom))
      ..lea(si, Memory.relative(_sealTo))
      ..binary(.sub, si, di)
      ..constant(dx, 1) // PROT_READ
      ..constant(ax, _protect.x64)
      ..syscall()
      ..test(ax, ax)
      ..jumpIf(.equal, ready)
      ..breakpoint()
      ..bind(ready);
  }
  a.binary(.xor, fp, fp);
  if (raw) {
    // System V starts a process with argc at RSP and rtld_fini in RDX.
    if (finalizer == null) {
      a.binary(.xor, dx, dx);
    } else {
      a.lea(dx, Memory.relative(finalizer));
    }
    a.tailCall(target);
    return a.finish().text;
  }
  a
    ..load(di, Memory(sp))
    ..lea(si, Memory(sp, offset: 8))
    ..call(target);
  if (finalizer != null) {
    // Preserve the status in a System V callee-saved register.
    a
      ..mov(X64Assembler.rbx, ax)
      ..call(finalizer);
  }
  a
    ..mov(di, finalizer == null ? ax : X64Assembler.rbx)
    ..constant(ax, _exitGroup.x64)
    ..syscall()
    ..breakpoint();
  return a.finish().text;
}
