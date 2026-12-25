part of 'views.dart';

// What `package:tls` names with a pragma. `hasCipherInstructions` tells whether
// the processor can do it. In that package is the same in plain Dart.

Int32x4 cipherRound(Int32x4 state, Int32x4 key) =>
    Int32x4._of(aesRound(state._halves, key._halves));

Int32x4 lastCipherRound(Int32x4 state, Int32x4 key) =>
    Int32x4._of(aesLastRound(state._halves, key._halves));

Int32x4 lowProduct(Int32x4 a, Int32x4 b) =>
    Int32x4._of(polynomialLow(a._halves, b._halves));

Int32x4 highProduct(Int32x4 a, Int32x4 b) =>
    Int32x4._of(polynomialHigh(a._halves, b._halves));

Int32x4 reversedBytes(Int32x4 value) {
  final order = Int32x4(0x0c0d0e0f, 0x08090a0b, 0x04050607, 0x00010203);
  return Int32x4._of(takeBytes(value._halves, order._halves));
}
