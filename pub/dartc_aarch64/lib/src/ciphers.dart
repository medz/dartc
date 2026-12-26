/// What tells whether a processor has the instructions for ciphers.
library;

import 'package:dartc_ir/ssa.dart' show cipherInstructions;
import 'package:dartc_isa/dartc_isa.dart' show CodeLabel;
import 'package:dartc_object/dartc_object.dart';

import '../assembler.dart';

/// Whether the processor has the instructions for ciphers: zero until a
/// function asks, and then one or two. Threads that ask together store the same
/// answer.
const cipherState = 'dartc.ciphers';

/// Answers [cipherInstructions] on Linux by the features that the kernel tells
/// each program in its auxiliary vector. Where that cannot be read, no.
Fragment linuxCipherProbe(String symbol) {
  const state = 9, file = 10, at = 11, end = 12, key = 13, sp = 31;
  const bytes = 512, features = 16, needed = 1 << 4 | 1 << 3; // PMULL and AES
  final a = Arm64Assembler();
  final next = CodeLabel(), store = CodeLabel(), known = CodeLabel();
  void kernel(int call) => a
    ..constant(8, call)
    ..supervisorCall();

  a
    ..address(state, cipherState)
    ..loadWidth(.word32, 0, state, 0)
    ..jumpIfZero(0, known, isZero: false)
    ..addSigned(sp, sp, -bytes)
    ..constant(at, 0x65732f636f72702f) // "/proc/se"
    ..constant(end, 0x00767875612f666c) // "lf/auxv"
    ..store(at, sp, 0)
    ..store(end, sp, 8)
    ..constant(0, -100) // AT_FDCWD
    ..addSigned(1, sp, 0)
    ..constant(2, 0x80000) // O_CLOEXEC
    ..constant(3, 0);
  kernel(56); // openat
  a
    ..mov(file, 0)
    ..constant(2, bytes);
  kernel(63); // read
  a
    ..mov(end, 0)
    ..mov(0, file);
  kernel(57); // close
  a
    ..constant(0, 1)
    ..addSigned(at, sp, 0)
    ..add(end, end, at)
    ..bind(next)
    ..cmp(at, end)
    ..jumpIf(.ge, store)
    ..loadPair(key, 2, at, 0)
    ..addSigned(at, at, 16)
    ..cmpImmediate(key, features)
    ..jumpIf(.ne, next)
    ..andImmediate(2, 2, needed)
    ..cmpImmediate(2, needed)
    ..jumpIf(.ne, store)
    ..constant(0, 2)
    ..bind(store)
    ..storeWidth(.word32, 0, state, 0)
    ..addSigned(sp, sp, bytes)
    ..bind(known)
    ..addSigned(0, 0, -1)
    ..ret();
  return Fragment.assembled(symbol, a.finish().text);
}

/// Answers [cipherInstructions] on Windows, which shows each program a page
/// with a byte for each feature.
Fragment windowsCipherProbe(String symbol) {
  // PF_ARM_V8_CRYPTO_INSTRUCTIONS_AVAILABLE of KUSER_SHARED_DATA.
  const features = 0x7ffe0274, ciphers = 30;
  final a = Arm64Assembler()
    ..constant(9, features + ciphers)
    ..loadWidth(.byte, 0, 9, 0)
    ..ret();
  return Fragment.assembled(symbol, a.finish().text);
}
