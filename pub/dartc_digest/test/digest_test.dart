import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:test/test.dart';

String _of(List<int> bytes) => hexOf(sha256(Uint8List.fromList(bytes)));

void main() {
  // https://csrc.nist.gov/projects/cryptographic-standards-and-guidelines/example-values
  test('the examples of the standard', () {
    expect(
      _of(const []),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      _of(ascii.encode('abc')),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      _of(
        ascii.encode(
          'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
        ),
      ),
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    );
    expect(
      _of(List.filled(1000000, 0x61)),
      'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    );
  });

  test('how the bytes are divided does not matter', () {
    for (var length = 0; length < 200; length++) {
      final bytes = Uint8List.fromList([
        for (var i = 0; i < length; i++) 7 * i & 255,
      ]);
      final whole = sha256(bytes);
      for (var part = 1; part <= 130; part += 43) {
        final digest = Sha256();
        for (var at = 0; at < length; at += part) {
          final end = at + part < length ? at + part : length;
          digest.add(Uint8List.sublistView(bytes, at, end));
        }
        expect(digest.close(), whole, reason: '$length by $part');
      }
    }
  });

  test('a fingerprint tells bytes that differ in one place or in length', () {
    final found = <String>{};
    var count = 0;
    void add(Uint8List bytes) {
      found.add(fingerprintOf(bytes));
      count++;
    }

    for (var length = 0; length < 40; length++) {
      add(Uint8List(length));
      for (var i = 0; i < length; i++) {
        add(Uint8List(length)..[i] = 1);
        add(Uint8List(length)..[i] = 0x80);
      }
    }
    expect(found, hasLength(count));
  });
}
