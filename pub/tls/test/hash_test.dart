import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/hash.dart';

import 'support/vectors.dart';

String _of(Hash hash, List<int> bytes) =>
    hexOf((hash..add(Uint8List.fromList(bytes))).close());

// https://csrc.nist.gov/projects/cryptographic-standards-and-guidelines/example-values
final _examples = [
  (
    Sha256.new,
    '',
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
  ),
  (
    Sha256.new,
    'abc',
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
  ),
  (
    Sha256.new,
    'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
    '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
  ),
  (
    Sha256.new,
    'a' * 1000000,
    'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
  ),
  (
    Sha512.sha384,
    '',
    '38b060a751ac96384cd9327eb1b1e36a21fdb71114be0743'
        '4c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b',
  ),
  (
    Sha512.sha384,
    'abc',
    'cb00753f45a35e8bb5a03d699ac65007272c32ab0eded163'
        '1a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7',
  ),
  (
    Sha512.sha384,
    'a' * 1000000,
    '9d0e1809716474cb086e834e310a4a1ced149e9c00f24852'
        '7972cec5704c2a5b07b8b3dc38ecc4ebae97ddd87f3d8985',
  ),
  (
    Sha512.new,
    '',
    'cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce'
        '47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e',
  ),
  (
    Sha512.new,
    'abc',
    'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a'
        '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
  ),
  (
    Sha512.new,
    'abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmn'
        'hijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu',
    '8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018'
        '501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909',
  ),
];

void main() {
  test('the examples of the standard', () {
    for (final (hash, input, digest) in _examples) {
      expect(_of(hash(), ascii.encode(input)), digest);
    }
  });

  test('inputs that end anywhere in a block', () {
    // The digest of the digests of 300 inputs, one of each length from 0. The
    // expected ones were computed with the hashlib of Python.
    for (final (hash, digest) in [
      (
        Sha256.new,
        'f65f14b090e805017546322e618401d41f0710c213e013a5131eb38bbe8f367f',
      ),
      (
        Sha512.sha384,
        'cb5c261a5471690f763a4168dfa3c2ee6011f568ecd03e25'
            'a3014563f430c32b8e7d3f10d1c89ed40ee89827b60e354e',
      ),
      (
        Sha512.new,
        '8dbfff7fba0e8bdbab57c3b7ce89219cf36e43c426ac64166db2ed89c603f2e1'
            '89f415de2614e940d4abc94ffb5f3db0da34196e9b42d6150fab1546a662ec58',
      ),
    ]) {
      final all = hash();
      for (var length = 0; length < 300; length++) {
        all.add(
          (hash()..add(
                Uint8List.fromList([for (var i = 0; i < length; i++) 7 * i]),
              ))
              .close(),
        );
      }
      expect(hexOf(all.close()), digest);
    }
  });

  test('how the input is divided does not matter, nor does a copy', () {
    final bytes = Uint8List.fromList([for (var i = 0; i < 400; i++) 7 * i]);
    for (final hash in [Sha256.new, Sha512.new]) {
      final whole = _of(hash(), bytes);
      for (var part = 1; part <= 270; part++) {
        final parts = hash();
        for (var at = 0; at < bytes.length; at += part) {
          final end = at + part;
          final last = end > bytes.length ? bytes.length : end;
          parts.add(Uint8List.sublistView(bytes, at, last));
          final copy = parts.copy()..add(Uint8List.sublistView(bytes, last));
          expect(hexOf(copy.close()), whole, reason: '$part to $last');
        }
        expect(hexOf(parts.close()), whole, reason: '$part');
      }
    }
  });
}
