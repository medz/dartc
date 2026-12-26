/// The functions of [FIPS 202](https://doi.org/10.6028/NIST.FIPS.202) that
/// ML-KEM needs.
library;

import 'dart:typed_data';

import 'wipe.dart';

/// SHA-3 or SHAKE, which take bytes and then give some.
final class Sponge._(
  /// How many bytes the state takes or gives at once.
  final int _rate,

  /// The bits that tell the functions apart, before the end of the input.
  final int _ending,
) {
  new sha3x256() : this._(136, 6);
  new sha3x512() : this._(72, 6);
  new shake128() : this._(168, 0x1f);
  new shake256() : this._(136, 0x1f);

  final _state = Int64List(25);

  /// Which byte of the state is next.
  var _at = 0;
  var _gives = false;

  void add(Uint8List bytes) {
    assert(!_gives);
    for (var i = 0; i < bytes.length; i++) {
      if (_at == _rate) _mix();
      _state[_at >> 3] ^= bytes[i] << 8 * (_at & 7);
      _at++;
    }
  }

  void _mix() {
    _permute(_state);
    _at = 0;
  }

  /// The next [count] bytes. Nothing more can be added then.
  Uint8List read(int count) {
    if (!_gives) {
      _gives = true;
      if (_at == _rate) _mix();
      _state[_at >> 3] ^= _ending << 8 * (_at & 7);
      _state[(_rate >> 3) - 1] ^= 1 << 63;
      _mix();
    }
    final bytes = Uint8List(count);
    for (var i = 0; i < count; i++) {
      if (_at == _rate) _mix();
      bytes[i] = _state[_at >> 3] >>> 8 * (_at & 7);
      _at++;
    }
    return bytes;
  }

  /// Overwrites what tells of the input.
  void clear() => wipe(_state);
}

/// What each round adds to the first word.
final _constants = () {
  final constants = Int64List(24);
  var register = 1;
  for (var round = 0; round < 24; round++) {
    for (var i = 0; i < 7; i++) {
      if (register & 1 != 0) constants[round] |= 1 << (1 << i) - 1;
      register = register << 1 ^ (register >> 7) * 0x171;
    }
  }
  return constants;
}();

@pragma('vm:prefer-inline')
int _turn(int x, int n) => x << n | x >>> 64 - n;

/// Keccak-f on the 25 words of [state].
void _permute(Int64List state) {
  final constants = _constants;
  for (var round = 0; round < 24; round++) {
    final a = state[0] ^ state[5] ^ state[10] ^ state[15] ^ state[20];
    final b = state[1] ^ state[6] ^ state[11] ^ state[16] ^ state[21];
    final c = state[2] ^ state[7] ^ state[12] ^ state[17] ^ state[22];
    final d = state[3] ^ state[8] ^ state[13] ^ state[18] ^ state[23];
    final e = state[4] ^ state[9] ^ state[14] ^ state[19] ^ state[24];
    final v = e ^ _turn(b, 1), w = a ^ _turn(c, 1), x = b ^ _turn(d, 1);
    final y = c ^ _turn(e, 1), z = d ^ _turn(a, 1);
    // Each word goes to another place and is turned.
    final s0 = state[0] ^ v;
    final s1 = _turn(state[6] ^ w, 44);
    final s2 = _turn(state[12] ^ x, 43);
    final s3 = _turn(state[18] ^ y, 21);
    final s4 = _turn(state[24] ^ z, 14);
    final s5 = _turn(state[3] ^ y, 28);
    final s6 = _turn(state[9] ^ z, 20);
    final s7 = _turn(state[10] ^ v, 3);
    final s8 = _turn(state[16] ^ w, 45);
    final s9 = _turn(state[22] ^ x, 61);
    final s10 = _turn(state[1] ^ w, 1);
    final s11 = _turn(state[7] ^ x, 6);
    final s12 = _turn(state[13] ^ y, 25);
    final s13 = _turn(state[19] ^ z, 8);
    final s14 = _turn(state[20] ^ v, 18);
    final s15 = _turn(state[4] ^ z, 27);
    final s16 = _turn(state[5] ^ v, 36);
    final s17 = _turn(state[11] ^ w, 10);
    final s18 = _turn(state[17] ^ x, 15);
    final s19 = _turn(state[23] ^ y, 56);
    final s20 = _turn(state[2] ^ x, 62);
    final s21 = _turn(state[8] ^ y, 55);
    final s22 = _turn(state[14] ^ z, 39);
    final s23 = _turn(state[15] ^ v, 41);
    final s24 = _turn(state[21] ^ w, 2);
    state[0] = s0 ^ ~s1 & s2 ^ constants[round];
    state[1] = s1 ^ ~s2 & s3;
    state[2] = s2 ^ ~s3 & s4;
    state[3] = s3 ^ ~s4 & s0;
    state[4] = s4 ^ ~s0 & s1;
    state[5] = s5 ^ ~s6 & s7;
    state[6] = s6 ^ ~s7 & s8;
    state[7] = s7 ^ ~s8 & s9;
    state[8] = s8 ^ ~s9 & s5;
    state[9] = s9 ^ ~s5 & s6;
    state[10] = s10 ^ ~s11 & s12;
    state[11] = s11 ^ ~s12 & s13;
    state[12] = s12 ^ ~s13 & s14;
    state[13] = s13 ^ ~s14 & s10;
    state[14] = s14 ^ ~s10 & s11;
    state[15] = s15 ^ ~s16 & s17;
    state[16] = s16 ^ ~s17 & s18;
    state[17] = s17 ^ ~s18 & s19;
    state[18] = s18 ^ ~s19 & s15;
    state[19] = s19 ^ ~s15 & s16;
    state[20] = s20 ^ ~s21 & s22;
    state[21] = s21 ^ ~s22 & s23;
    state[22] = s22 ^ ~s23 & s24;
    state[23] = s23 ^ ~s24 & s20;
    state[24] = s24 ^ ~s20 & s21;
  }
}
