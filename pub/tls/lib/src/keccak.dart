/// The functions of [FIPS 202](https://doi.org/10.6028/NIST.FIPS.202) that
/// ML-KEM needs.
library;

import 'dart:typed_data';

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
  void clear() => _state.fillRange(0, 25, 0);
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

/// Which word takes the place of the one before it, from the second word on, and
/// how far that is turned.
const _places = [
  10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, //
  15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1,
];
const _turns = [
  1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, //
  27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44,
];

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
    for (var i = 0; i < 25; i += 5) {
      state[i] ^= v;
      state[i + 1] ^= w;
      state[i + 2] ^= x;
      state[i + 3] ^= y;
      state[i + 4] ^= z;
    }
    var moved = state[1];
    for (var i = 0; i < 24; i++) {
      final place = _places[i], next = state[place];
      state[place] = _turn(moved, _turns[i]);
      moved = next;
    }
    for (var i = 0; i < 25; i += 5) {
      final a = state[i], b = state[i + 1], c = state[i + 2];
      final d = state[i + 3], e = state[i + 4];
      state[i] = a ^ ~b & c;
      state[i + 1] = b ^ ~c & d;
      state[i + 2] = c ^ ~d & e;
      state[i + 3] = d ^ ~e & a;
      state[i + 4] = e ^ ~a & b;
    }
    state[0] ^= constants[round];
  }
}
