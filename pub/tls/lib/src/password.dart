/// How a password protects the keys and certificates of files.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'block_cipher.dart';
import 'der.dart';
import 'failure.dart';
import 'hash.dart';
import 'hmac.dart';
import 'md5.dart';

/// A password for files of
/// [PKCS #5](https://www.rfc-editor.org/rfc/rfc8018),
/// [PKCS #12](https://www.rfc-editor.org/rfc/rfc7292) and OpenSSL.
final class Password._(
  final Uint8List _bytes,

  /// Its units of 16 bits and a zero, which PKCS #12 wants.
  final Uint8List _wide,
) {
  factory(String text) => Password._(
    utf8.encode(text),
    Uint8List.fromList([
      for (final unit in text.codeUnits) ...[unit >> 8, unit & 255],
      ...[0, 0],
    ]),
  );

  /// What some programs take for an empty password in PKCS #12.
  static final none = Password._(Uint8List(0), Uint8List(0));

  /// What [data] is that the encoded [algorithm] of PKCS #5 or PKCS #12
  /// encrypted.
  Uint8List open(DerReader algorithm, Uint8List data) {
    final id = algorithm.value(Tag.identifier);
    final parameters = algorithm.read(Tag.sequence);
    algorithm.close();
    if (isSame(id, const [..._pkcs5, 13])) return _open2(parameters, data);
    final salt = parameters.value(Tag.octetString);
    final rounds = roundsIn(parameters);
    parameters.close();
    Uint8List derived(int purpose, int size) =>
        _derivedFor(purpose, Sha1.new, salt, rounds, size);
    if (isBelow(id, _pkcs12)) {
      if (id.last == 3) {
        return _decrypted(Des(derived(1, 24)), data, derived(2, 8));
      }
      if (id.last == 6) {
        return _decrypted(WeakRc2(derived(1, 5)), data, derived(2, 8));
      }
    }
    if (isBelow(id, _pkcs5) && (id.last == 3 || id.last == 10)) {
      Uint8List digest(Uint8List data) =>
          id.last == 3 ? md5(data) : (Sha1()..add(data)).close();
      // [RFC 8018, 6.1](https://www.rfc-editor.org/rfc/rfc8018#section-6.1)
      var key = digest(_joined(_bytes, salt));
      for (var i = 1; i < rounds; i++) {
        key = digest(key);
      }
      return _decrypted(
        Des(Uint8List.sublistView(key, 0, 8)),
        data,
        Uint8List.sublistView(key, 8, 16),
      );
    }
    throw _unknown;
  }

  /// The private key in [bytes], in the format of PKCS #8 for encrypted ones.
  /// [RFC 5958, 3](https://www.rfc-editor.org/rfc/rfc5958#section-3)
  Uint8List openKey(Uint8List bytes) {
    final file = DerReader(bytes), parts = file.read(Tag.sequence);
    file.close();
    final algorithm = parts.read(Tag.sequence);
    final data = parts.value(Tag.octetString);
    parts.close();
    return open(algorithm, data);
  }

  /// [RFC 8018, 6.2](https://www.rfc-editor.org/rfc/rfc8018#section-6.2)
  Uint8List _open2(DerReader parameters, Uint8List data) {
    final derivation = parameters.read(Tag.sequence);
    final cipher = parameters.read(Tag.sequence);
    parameters.close();
    if (!isSame(derivation.value(Tag.identifier), const [..._pkcs5, 12])) {
      throw _unknown;
    }
    final how = derivation.read(Tag.sequence);
    derivation.close();
    final salt = how.value(Tag.octetString), rounds = roundsIn(how);
    // The cipher tells the size too.
    if (how.tag == Tag.integer) how.integer();
    var hash = Sha1.new as Hash Function();
    if (how.readIf(Tag.sequence) case final function?) {
      final id = function.value(Tag.identifier);
      if (!isBelow(id, _digests)) throw _unknown;
      hash = switch (id.last) {
        7 => Sha1.new,
        9 => Sha256.new,
        10 => Sha512.sha384,
        11 => Sha512.new,
        _ => throw _unknown,
      };
    }
    how.close();
    final id = cipher.value(Tag.identifier);
    final first = cipher.value(Tag.octetString);
    cipher.close();
    Uint8List key(int size) => _derived(hash, salt, rounds, size);
    if (isSame(id, _tripleDes)) return _decrypted(Des(key(24)), data, first);
    final size = !isBelow(id, _aes)
        ? throw _unknown
        : switch (id.last) {
            2 => 16,
            22 => 24,
            42 => 32,
            _ => throw _unknown,
          };
    return _decrypted(Aes(key(size)), data, first);
  }

  /// What [data] is that OpenSSL encrypted in the way that the header
  /// `DEK-Info` of its old files [tells].
  Uint8List openOld(String tells, Uint8List data) {
    final comma = tells.indexOf(',');
    if (comma < 0) throw malformed;
    final digits = tells.substring(comma + 1).trim();
    final first = Uint8List(digits.length ~/ 2);
    for (var i = 0; i < first.length; i++) {
      first[i] =
          int.tryParse(digits.substring(2 * i, 2 * i + 2), radix: 16) ??
          (throw malformed);
    }
    if (first.length < 8) throw malformed;
    final (size, make) = switch (tells.substring(0, comma).trim()) {
      'AES-128-CBC' => (16, Aes.new as BlockCipher Function(Uint8List)),
      'AES-192-CBC' => (24, Aes.new),
      'AES-256-CBC' => (32, Aes.new),
      'DES-EDE3-CBC' => (24, Des.new),
      'DES-CBC' => (8, Des.new),
      _ => throw _unknown,
    };
    final secret = _joined(_bytes, Uint8List.sublistView(first, 0, 8));
    final key = Uint8List(size);
    var last = Uint8List(0);
    for (var at = 0; at < size; at += 16) {
      last = md5(_joined(last, secret));
      key.setRange(at, at + 16 < size ? at + 16 : size, last);
    }
    return _decrypted(make(key), data, first);
  }

  /// Whether [code] is that of [data] by the [hash] of PKCS #12.
  /// [RFC 7292, 5.1](https://www.rfc-editor.org/rfc/rfc7292#section-5.1)
  bool proves(
    Uint8List data,
    Hash Function() hash,
    Uint8List salt,
    int rounds,
    Uint8List code,
  ) => isSame(
    Hmac(
      hash,
      _derivedFor(3, hash, salt, rounds, hash().digestBytes),
    ).of([data]),
    code,
  );

  /// [RFC 8018, 5.2](https://www.rfc-editor.org/rfc/rfc8018#section-5.2)
  Uint8List _derived(
    Hash Function() hash,
    Uint8List salt,
    int rounds,
    int size,
  ) {
    final code = Hmac(hash, _bytes),
        key = Uint8List(size),
        number = ByteData(4);
    for (var at = 0, i = 1; at < size; i++) {
      number.setUint32(0, i);
      var last = code.of([salt, Uint8List.sublistView(number)]);
      final sum = Uint8List.fromList(last);
      for (var round = 1; round < rounds; round++) {
        last = code.of([last]);
        for (var j = 0; j < sum.length; j++) {
          sum[j] ^= last[j];
        }
      }
      for (var j = 0; j < sum.length && at < size; j++) {
        key[at++] = sum[j];
      }
    }
    return key;
  }

  /// [RFC 7292, B.2](https://www.rfc-editor.org/rfc/rfc7292#appendix-B.2)
  Uint8List _derivedFor(
    int purpose,
    Hash Function() hash,
    Uint8List salt,
    int rounds,
    int size,
  ) {
    final block = hash().blockBytes, key = Uint8List(size);
    // As often as it takes to fill blocks.
    int filled(Uint8List bytes) =>
        bytes.isEmpty ? 0 : ((bytes.length - 1) ~/ block + 1) * block;
    final own = filled(salt), input = Uint8List(own + filled(_wide));
    for (var i = 0; i < input.length; i++) {
      input[i] = i < own
          ? salt[i % salt.length]
          : _wide[(i - own) % _wide.length];
    }
    final start = Uint8List(block)..fillRange(0, block, purpose);
    for (var at = 0; at < size;) {
      var last =
          (hash()
                ..add(start)
                ..add(input))
              .close();
      for (var round = 1; round < rounds; round++) {
        last = (hash()..add(last)).close();
      }
      for (var j = 0; j < last.length && at < size; j++) {
        key[at++] = last[j];
      }
      // Each block of the input grows by the result and one.
      for (var end = block; end <= input.length; end += block) {
        var carry = 1;
        for (var i = 1; i <= block; i++) {
          carry += input[end - i] + last[(block - i) % last.length];
          input[end - i] = carry;
          carry >>= 8;
        }
      }
    }
    return key;
  }

  static Uint8List _decrypted(
    BlockCipher cipher,
    Uint8List data,
    Uint8List first,
  ) {
    if (first.length != cipher.blockBytes) throw malformed;
    final text = cipher.decrypt(data, first);
    // What ends as it should with a wrong password hardly starts so too.
    if (text == null || text.isEmpty || text[0] != Tag.sequence) {
      throw wrongPassword;
    }
    return text;
  }

  static Uint8List _joined(Uint8List a, Uint8List b) =>
      Uint8List(a.length + b.length)
        ..setAll(0, a)
        ..setAll(a.length, b);

  /// How often the next value of [parameters] says to repeat a step.
  ///
  /// Throws a [TlsFailure] where that would take minutes, since who made the file
  /// chose it.
  static int roundsIn(DerReader parameters) {
    const most = 10000000;
    final rounds = parameters.count(most + 1);
    if (rounds <= most) return rounds;
    throw const TlsFailure(
      .internalError,
      'The password of the file takes too long to check.',
    );
  }

  static const _unknown = TlsFailure(
    .internalError,
    'The file is encrypted in a way that is not known.',
  );

  /// The identifiers of PKCS #5 and of the ciphers of PKCS #12 start so, those
  /// of codes with a hash, and those of AES.
  static const _rsaData = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d];
  static const _pkcs5 = [..._rsaData, 1, 5];
  static const _pkcs12 = [..._rsaData, 1, 12, 1];
  static const _digests = [..._rsaData, 2];
  static const _aes = [0x60, 0x86, 0x48, 1, 0x65, 3, 4, 1];
  static const _tripleDes = [..._rsaData, 3, 7];
}

const wrongPassword = TlsFailure(.internalError, 'The password is wrong.');
