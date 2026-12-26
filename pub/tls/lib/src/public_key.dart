/// The keys of certificates, and the signatures that these make and check.
library;

import 'dart:math' show Random;
import 'dart:typed_data';

import 'curve.dart';
import 'der.dart';
import 'failure.dart';
import 'hash.dart';
import 'key_exchange.dart' show randomBytes;
import 'rsa.dart';

/// How a signature is made.
enum SignatureScheme() {
  /// RSA with the padding of PKCS #1 v1.5.
  pkcs1,

  /// RSA with the padding of PSS.
  pss,

  /// A curve of NIST.
  ecdsa,
}

/// A way to make signatures, with a hash.
final class SignatureAlgorithm(
  final SignatureScheme scheme,
  final Hash Function() hash,
) {
  /// What the encoded [identifier] names, or null if signatures of that kind
  /// are not to be trusted or not known. That includes all with SHA-1.
  static SignatureAlgorithm? of(Uint8List identifier) {
    final parts = DerReader(identifier).read(Tag.sequence);
    final id = parts.value(Tag.identifier);
    if (_isBelow(id, _pkcs1)) {
      if (id.last == 10) return _pss(parts.read(Tag.sequence));
      final hash = switch (id.last) {
        11 => Sha256.new,
        12 => Sha512.sha384,
        13 => Sha512.new,
        _ => null,
      };
      if (hash == null) return null;
      _nothing(parts);
      return .new(.pkcs1, hash);
    }
    if (!_isBelow(id, _ecdsa)) return null;
    final hash = switch (id.last) {
      2 => Sha256.new,
      3 => Sha512.sha384,
      4 => Sha512.new,
      _ => null,
    };
    if (hash == null) return null;
    parts.close();
    return .new(.ecdsa, hash);
  }

  /// PSS with [parameters], or null if they are not those that TLS uses: one
  /// hash for all, and a salt as long as its digest.
  static SignatureAlgorithm? _pss(DerReader parameters) {
    DerReader? next(int tag) => parameters.readIf(tag);
    final own = next(0xa0)?.read(Tag.sequence);
    final mask = next(0xa1)?.read(Tag.sequence);
    final salt = next(0xa2)?.count(256);
    // What is left out is for SHA-1.
    if (own == null || mask == null || salt == null) return null;
    if (!parameters.isEmpty) return null;
    if (!isSame(mask.value(Tag.identifier), _mask)) return null;
    final (hash, bytes) = _hash(own);
    if (hash == null || _hash(mask.read(Tag.sequence)).$1 != hash) return null;
    return salt == bytes ? .new(.pss, hash) : null;
  }

  /// The hash that [identifier] names, if it is known, and the length of its
  /// digests.
  static (Hash Function()?, int) _hash(DerReader identifier) {
    final id = identifier.value(Tag.identifier);
    _nothing(identifier);
    if (!_isBelow(id, _sha2)) return (null, 0);
    return switch (id.last) {
      1 => (Sha256.new, 32),
      2 => (Sha512.sha384, 48),
      3 => (Sha512.new, 64),
      _ => (null, 0),
    };
  }
}

/// A key that checks signatures.
sealed class PublicKey() {
  /// The key that the encoded [information] of a certificate holds, or null if
  /// it is damaged, too weak or of a kind that is not known.
  static PublicKey? of(Uint8List information) {
    try {
      return _read(information);
    } on TlsFailure {
      return null;
    }
  }

  static PublicKey? _read(Uint8List information) {
    final parts = DerReader(information).read(Tag.sequence);
    final algorithm = parts.read(Tag.sequence), key = parts.bits();
    parts.close();
    final id = algorithm.value(Tag.identifier);
    if (_isRsa(id)) {
      _nothing(algorithm);
      final reader = DerReader(key), numbers = reader.read(Tag.sequence);
      reader.close();
      final modulus = numbers.positive(), exponent = numbers.positive();
      numbers.close();
      // The key keeps both, and the bytes of a certificate belong to others.
      final rsa = RsaKey.of(
        Uint8List.fromList(modulus),
        Uint8List.fromList(exponent),
      );
      return rsa == null ? null : _RsaPublicKey(rsa);
    }
    if (!isSame(id, _elliptic) || algorithm.tag != Tag.identifier) return null;
    final name = algorithm.value(Tag.identifier);
    algorithm.close();
    final curve = _curveOf(name);
    return curve == null ? null : _CurvePublicKey(curve, key);
  }

  /// The curve of the key, or null if it is of RSA.
  Curve? get curve;

  /// Whether [signature] is one of [data] by the owner of this key.
  bool verify(
    SignatureAlgorithm algorithm,
    Uint8List data,
    Uint8List signature,
  );
}

final class _RsaPublicKey(final RsaKey _key) extends PublicKey {
  @override
  Curve? get curve => null;

  @override
  bool verify(
    SignatureAlgorithm algorithm,
    Uint8List data,
    Uint8List signature,
  ) {
    final hash = algorithm.hash, digest = (hash()..add(data)).close();
    return switch (algorithm.scheme) {
      .pkcs1 => _key.verify(digest, signature),
      .pss => _key.verifyPss(hash, digest, signature),
      .ecdsa => false,
    };
  }
}

final class _CurvePublicKey(@override final Curve curve, final Uint8List _point)
    extends PublicKey {
  @override
  bool verify(
    SignatureAlgorithm algorithm,
    Uint8List data,
    Uint8List signature,
  ) {
    if (algorithm.scheme != .ecdsa) return false;
    final Uint8List r, s;
    try {
      final reader = DerReader(signature), numbers = reader.read(Tag.sequence);
      reader.close();
      r = numbers.positive();
      s = numbers.positive();
      numbers.close();
    } on TlsFailure {
      return false;
    }
    final length = curve.bytes;
    if (r.length > length || s.length > length) return false;
    Uint8List padded(Uint8List number) =>
        Uint8List(length)..setAll(length - number.length, number);
    final digest = (algorithm.hash()..add(data)).close();
    return curve.verify(_point, digest, padded(r), padded(s));
  }
}

/// A key that makes signatures.
sealed class PrivateKey() {
  /// The key in [bytes], in the format of
  /// [PKCS #8](https://www.rfc-editor.org/rfc/rfc5958), of
  /// [PKCS #1](https://www.rfc-editor.org/rfc/rfc8017#appendix-A.1.2) or of
  /// [SEC 1](https://www.rfc-editor.org/rfc/rfc5915).
  ///
  /// Throws a [TlsFailure] if it is damaged, or of a kind that has no
  /// [PublicKey] either.
  static PrivateKey of(Uint8List bytes) {
    try {
      if (_read(bytes) case final key?) return key;
    } on TlsFailure {
      throw const TlsFailure(
        .internalError,
        'The private key is not well formed.',
      );
    }
    throw const TlsFailure(
      .internalError,
      'The private key is weak or of a kind that is not known.',
    );
  }

  static PrivateKey? _read(Uint8List bytes) {
    final file = DerReader(bytes), parts = file.read(Tag.sequence);
    file.close();
    parts.integer();
    switch (parts.tag) {
      case Tag.integer:
        return _rsa(parts);
      case Tag.octetString:
        return _onCurve(null, parts);
    }
    final algorithm = parts.read(Tag.sequence);
    final id = algorithm.value(Tag.identifier);
    final reader = DerReader(parts.value(Tag.octetString));
    final key = reader.read(Tag.sequence);
    reader.close();
    key.integer();
    if (_isRsa(id)) {
      _nothing(algorithm);
      return _rsa(key);
    }
    if (!isSame(id, _elliptic) || algorithm.tag != Tag.identifier) return null;
    return _onCurve(algorithm.value(Tag.identifier), key);
  }

  static PrivateKey? _rsa(DerReader numbers) {
    final modulus = numbers.positive(), exponent = numbers.positive();
    // The private exponent, which those for the primes stand for.
    numbers.positive();
    final [p, q, forP, forQ, inverse] = [
      for (var i = 0; i < 5; i++) numbers.positive(),
    ];
    numbers.close();
    final key = RsaPrivateKey.of(
      modulus,
      exponent,
      p: p,
      q: q,
      forP: forP,
      forQ: forQ,
      inverse: inverse,
    );
    return key == null ? null : _RsaPrivateKey(key);
  }

  static PrivateKey? _onCurve(Uint8List? name, DerReader parts) {
    final number = parts.value(Tag.octetString);
    final own = parts.readIf(0xa0)?.value(Tag.identifier) ?? name;
    if (own == null || name != null && !isSame(own, name)) throw malformed;
    final curve = _curveOf(own);
    if (curve == null) return null;
    // Some leave zeros out.
    final rest = curve.bytes - number.length;
    if (rest < 0) throw malformed;
    final key = Uint8List(curve.bytes)..setAll(rest, number);
    return curve.publicKey(key) == null
        ? throw malformed
        : _CurvePrivateKey(curve, key);
  }

  /// The curve of the key, or null if it is of RSA.
  Curve? get curve;

  /// A signature of [data], which takes bytes of [random].
  Uint8List sign(SignatureAlgorithm algorithm, Uint8List data, Random random);
}

final class _RsaPrivateKey(final RsaPrivateKey _key) extends PrivateKey {
  @override
  Curve? get curve => null;

  @override
  Uint8List sign(SignatureAlgorithm algorithm, Uint8List data, Random random) {
    final hash = algorithm.hash, digest = (hash()..add(data)).close();
    return switch (algorithm.scheme) {
      .pkcs1 => _key.sign(digest),
      .pss => _key.signPss(hash, digest, randomBytes(random, digest.length)),
      .ecdsa => throw ArgumentError.value(algorithm.scheme),
    };
  }
}

final class _CurvePrivateKey(@override final Curve curve, final Uint8List _key)
    extends PrivateKey {
  @override
  Uint8List sign(SignatureAlgorithm algorithm, Uint8List data, Random random) {
    final hash = algorithm.hash, digest = (hash()..add(data)).close();
    final (r, s) = curve.sign(_key, hash, digest, randomBytes(random, 32));
    final numbers = [
      for (final number in [r, s]) ..._integer(number),
    ];
    return Uint8List.fromList([Tag.sequence, numbers.length, ...numbers]);
  }

  /// The encoding of [number].
  static List<int> _integer(Uint8List number) {
    final digits = number.skipWhile((byte) => byte == 0);
    final bytes = [if (digits.first > 127) 0, ...digits];
    return [Tag.integer, bytes.length, ...bytes];
  }
}

/// Reads the parameters of an algorithm that has none, which may be written as
/// nothing. [RFC 4055](https://www.rfc-editor.org/rfc/rfc4055#section-5)
void _nothing(DerReader parameters) {
  if (parameters.readIf(Tag.nothing) case final empty?) empty.close();
  parameters.close();
}

/// Whether the identifier [id] is that of [parent] and one more number below
/// 128.
bool _isBelow(Uint8List id, List<int> parent) =>
    id.length == parent.length + 1 &&
    isSame(Uint8List.sublistView(id, 0, parent.length), parent);

bool _isRsa(Uint8List id) => _isBelow(id, _pkcs1) && id.last == 1;

Curve? _curveOf(Uint8List name) => isSame(name, _p256)
    ? .p256
    : isSame(name, _p384)
    ? .p384
    : null;

/// The identifiers of the algorithms of PKCS #1 start so, those of ECDSA with
/// SHA-2, and those of SHA-2.
const _pkcs1 = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1];
const _ecdsa = [0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3];
const _sha2 = [0x60, 0x86, 0x48, 1, 0x65, 3, 4, 2];

/// The identifiers of the mask of PSS, of keys of curves, and of the curves.
const _mask = [..._pkcs1, 8];
const _elliptic = [0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1];
const _p256 = [0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7];
const _p384 = [0x2b, 0x81, 4, 0, 0x22];
