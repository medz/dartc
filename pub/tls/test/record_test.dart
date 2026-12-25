import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/aead.dart';
import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/record.dart';

import 'support/records.dart';
import 'support/vectors.dart';

/// [length] bytes that count.
Uint8List _bytes(int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) i]);

/// A record that holds [text] without protection.
Uint8List _plain(Uint8List text) =>
    Unprotected().seal(ContentType.handshake, text);

/// A protection with some key.
Protection _protection(CipherSuite suite) {
  final cipher = suite.cipher, key = _bytes(cipher.keyBytes);
  return suite.signer == null
      ? Protection13(key, _bytes(12), cipher)
      : Protection12(key, _bytes(Protection12.startBytes(cipher)), cipher);
}

void main() {
  group('what arrives', () {
    test('may end anywhere in a record', () {
      final records = [
        for (final length in [1, 0, 300, 16384]) _bytes(length),
      ];
      final all = [for (final text in records) ..._plain(text)];
      for (final step in [1, 2, 5, 7, 311, all.length]) {
        final reader = RecordReader(), found = <List<int>>[];
        for (var at = 0; at < all.length; at += step) {
          final end = at + step < all.length ? at + step : all.length;
          reader.add(Uint8List.fromList(all.sublist(at, end)));
          for (
            var record = reader.next(longestText);
            record != null;
            record = reader.next(longestText)
          ) {
            found.add(record.sublist(5));
          }
        }
        expect(found, records);
        expect(reader.isEmpty, isTrue);
      }
    });

    test('may wait until somebody reads it', () {
      final reader = RecordReader();
      for (var i = 0; i < 3000; i++) {
        reader.add(_plain(Uint8List(50)..fillRange(0, 50, i & 255)));
      }
      for (var i = 0; i < 3000; i++) {
        expect(reader.next(longestText)?.sublist(5), everyElement(i & 255));
      }
      expect(reader.next(longestText), isNull);
    });

    test('has a limit', () {
      final reader = RecordReader()..add(Uint8List.fromList([22, 3, 3, 1, 1]));
      expect(() => reader.next(256), throwsAlert(.recordOverflow));
      expect(reader.next(257), isNull);
    });

    test('is of TLS', () {
      for (final first in [0, 19, 24, 0x48, 255]) {
        final reader = RecordReader()..add(Uint8List.fromList([first]));
        expect(() => reader.next(256), throwsAlert(.unexpectedMessage));
      }
    });
  });

  for (final suite in CipherSuite.values) {
    group(suite.name, () {
      test('shows what it hid', () {
        final from = _protection(suite), to = _protection(suite);
        for (final length in [0, 1, 47, 48, 63, 64, 1000, longestText]) {
          final text = _bytes(length);
          final record = from.seal(ContentType.alert, text);
          expect(record.length - 5, lessThanOrEqualTo(to.limit));
          expect(record[3] << 8 | record[4], record.length - 5);
          expect(shownBy(to, record), [ContentType.alert, ...text]);
        }
        expect((from.count, to.count), (8, 8));
      });

      test('refuses what somebody changed', () {
        final record = _protection(suite).seal(23, _bytes(20));
        // The version and the length say nothing, but where the tag covers
        // them.
        for (var i = 0; i < record.length; i++) {
          if (suite.signer != null && i > 0 && i < 5) continue;
          final changed = Uint8List.fromList(record)..[i] ^= 1;
          expect(
            () => _protection(suite).open(changed),
            throwsAlert(.badRecordMac),
            reason: '$i',
          );
        }
        for (var length = 5; length < record.length; length++) {
          final less = Uint8List.sublistView(record, 0, length);
          expect(
            () => _protection(suite).open(less),
            throwsAlert(.badRecordMac),
          );
        }
      });

      test('refuses records in another order', () {
        final from = _protection(suite), to = _protection(suite);
        from.seal(23, _bytes(20));
        final second = from.seal(23, _bytes(20));
        expect(() => to.open(second), throwsAlert(.badRecordMac));
      });

      test('forgets its key', () {
        final protection = _protection(suite)..clear();
        expect(() => protection.seal(23, _bytes(1)), throwsStateError);
      });
    });
  }

  group('TLS 1.3', () {
    /// A record whose hidden bytes are [text].
    Uint8List record(Uint8List text) {
      final header = Uint8List.fromList([
        ...[23, 3, 3, text.length + 16 >> 8, text.length + 16 & 255],
      ]);
      final aead = Cipher.aes128.use(_bytes(16));
      return Uint8List.fromList([
        ...header,
        ...aead.seal(_bytes(12), header, text),
      ]);
    }

    List<int> open(Uint8List text) =>
        shownBy(_protection(.aes128), record(text));

    test('takes zeros after the type', () {
      final text = Uint8List(100)..setAll(0, [1, 0, 2, 22]);
      expect(open(text), [22, 1, 0, 2]);
    });

    test('needs a type', () {
      expect(() => open(Uint8List(9)), throwsAlert(.unexpectedMessage));
      expect(() => open(Uint8List(0)), throwsAlert(.unexpectedMessage));
    });

    test('has a limit for text, type and zeros', () {
      final longest = Uint8List(longestText + 1)..[7] = 23;
      expect(open(longest), hasLength(8));
      final longer = Uint8List(longestText + 2)..[7] = 23;
      expect(() => open(longer), throwsAlert(.recordOverflow));
    });
  });

  test('TLS 1.2 has the nonces and the tags of its standards', () {
    for (final suite in [CipherSuite.rsaAes256, CipherSuite.rsaChaCha20]) {
      final isExplicit = suite == .rsaAes256;
      final protection = _protection(suite)..seal(23, _bytes(3));
      final aead = suite.cipher.use(_bytes(32));
      final additional = [0, 0, 0, 0, 0, 0, 0, 1, 23, 3, 3, 0, 3];
      final nonce = isExplicit
          ? [0, 1, 2, 3, 0, 0, 0, 0, 0, 0, 0, 1]
          : [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 10];
      expect(protection.seal(23, _bytes(3)), [
        ...[23, 3, 3, 0, isExplicit ? 27 : 19],
        if (isExplicit) ...nonce.sublist(4),
        ...aead.seal(
          Uint8List.fromList(nonce),
          Uint8List.fromList(additional),
          _bytes(3),
        ),
      ]);
    }
    final long = _protection(.rsaAes128).seal(23, Uint8List(longestText + 1));
    expect(
      () => _protection(.rsaAes128).open(long),
      throwsAlert(.recordOverflow),
    );
  });

  test('the first record has the version that old servers want', () {
    final protection = Unprotected();
    expect(hexOf(protection.seal(22, _bytes(1))), '160301000100');
    expect(hexOf(protection.seal(22, _bytes(1))), '160303000100');
    expect(Aead.tagBytes, 16);
  });
}
