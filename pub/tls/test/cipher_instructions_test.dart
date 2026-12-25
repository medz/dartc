import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/aes_gcm.dart';
import 'package:tls/src/aes_gcm_lanes.dart';
import 'package:tls/src/cipher_instructions.dart';
import 'package:tls/src/hash.dart';

import 'support/instructions.dart';
import 'support/vectors.dart';

void main() {
  test('AES takes the instructions that the processor has', () {
    final facts = RegExp(r'^(?:flags|Features)\s*:(.*)$', multiLine: true);
    final file = File('/proc/cpuinfo').readAsStringSync();
    final has = facts.firstMatch(file)![1]!.trim().split(' ').toSet();
    final wanted = has.contains('sse2')
        ? const ['aes', 'pclmulqdq', 'ssse3']
        : const ['aes', 'pmull'];
    expect(hasCipherInstructions(), !isInVm && has.containsAll(wanted));
    expect(AesGcm(Uint8List(16)) is AesGcmOfLanes, hasCipherInstructions());
  }, testOn: 'linux');

  test('rounds, products and orders are those of the standards', () {
    // The first and the last round of appendix B of FIPS 197.
    final state = _block('193de3bea0f4e22b9ac68d2ae9f84808');
    final key = _block('a0fafe1788542cb123a339392a6c7605');
    expect(_text(cipherRound(state, key)), 'a49c7ff2689f352b6b5bea43026a5049');
    final late = _block('eb40f21e592e38848ba113e71bc342d2');
    final last = _block('d014f9a8c9ee2589e13f0cc8b6630ca6');
    expect(
      _text(lastCipherRound(late, last)),
      '3925841d02dc09fbdc118597196a0b32',
    );
    // (x + 1)² = x² + 1, and x⁶³ · x⁶³ = x¹²⁶.
    final a = Int32x4(3, 0, 0, 1 << 31);
    expect(_text(lowProduct(a, a)), '05000000000000000000000000000000');
    expect(_text(highProduct(a, a)), '00000000000000000000000000000040');
    expect(_text(reversedBytes(state)), '0848f8e92a8dc69a2be2f4a0bee33d19');
  }, skip: !runsLanes);

  // The Dart VM runs the bodies of the functions, and dartc the instructions.
  test('the instructions do what their bodies say', () {
    final all = Sha256();
    for (var i = 0; i < 400; i++) {
      final random = (Sha256()..add([i & 255, i >> 8].bytes)).close();
      final [a, b] = Int32x4List.sublistView(random);
      [
        cipherRound(a, b),
        lastCipherRound(a, b),
        lowProduct(a, b),
        highProduct(a, b),
        reversedBytes(a),
      ].map(_text).map(bytesOf).forEach(all.add);
    }
    expect(
      hexOf(all.close()),
      '14e64735d25fab4ccdd9ae0f00a973c1551cb6dbadf2e304f871835c5633c138',
    );
  }, skip: !runsLanes);
}

extension on List<int> {
  Uint8List get bytes => Uint8List.fromList(this);
}

Int32x4 _block(String text) => Int32x4List.sublistView(bytesOf(text))[0];

String _text(Int32x4 block) =>
    hexOf(Uint8List.sublistView(Int32x4List(1)..[0] = block));
