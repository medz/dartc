/// Files of certificates and a key that a password protects,
/// [PKCS #12](https://www.rfc-editor.org/rfc/rfc7292).
library;

import 'dart:typed_data';

import 'ber.dart';
import 'der.dart';
import 'failure.dart';
import 'hash.dart';
import 'password.dart';

/// What a file holds.
final class Pkcs12._(final List<Uint8List> certificates, final Uint8List? key) {
  /// Reads [file]. Throws a [TlsFailure] if it is damaged, if it is protected
  /// in a way that is not known, or if [password] is not its password.
  factory read(Uint8List file, String password) {
    try {
      return _read(file, password);
    } on TlsFailure catch (failure) {
      if (!identical(failure, malformed)) rethrow;
      throw const TlsFailure(.internalError, 'The file is not well formed.');
    }
  }

  static Pkcs12 _read(Uint8List file, String password) {
    final reader = DerReader(derOf(file)), parts = reader.read(Tag.sequence);
    reader.close();
    if (parts.count(4) != 3) throw malformed;
    final (kind, content) = _contentOf(parts.read(Tag.sequence));
    // The other kind is signed with a key instead of a password.
    if (kind != _data) throw _unknown;
    final contents = content.value(Tag.octetString);
    var opener = Password(password);
    if (parts.readIf(Tag.sequence) case final proof?) {
      final sum = proof.read(Tag.sequence), algorithm = sum.read(Tag.sequence);
      final hash = _hashOf(algorithm.value(Tag.identifier));
      final code = sum.value(Tag.octetString);
      final salt = proof.value(Tag.octetString);
      final rounds = proof.isEmpty ? 1 : Password.roundsIn(proof);
      bool fits(Password password) =>
          password.proves(contents, hash, salt, rounds, code);
      if (!fits(opener)) {
        if (password.isNotEmpty || !fits(.none)) throw wrongPassword;
        opener = .none;
      }
    }
    final certificates = <Uint8List>[];
    Uint8List? key;
    final all = _listIn(contents);
    while (!all.isEmpty) {
      final (kind, content) = _contentOf(all.read(Tag.sequence));
      final bags = _listIn(switch (kind) {
        _data => content.value(Tag.octetString),
        _encryptedData => _opened(content.read(Tag.sequence), opener),
        _ => throw _unknown,
      });
      while (!bags.isEmpty) {
        final bag = bags.read(Tag.sequence), id = bag.value(Tag.identifier);
        final value = bag.read(0xa0);
        if (!isBelow(id, _bags)) continue;
        switch (id.last) {
          case 1:
            key ??= value.element(Tag.sequence);
          case 2:
            key ??= opener.openKey(value.element(Tag.sequence));
          case 3:
            final certificate = value.read(Tag.sequence);
            final kind = certificate.value(Tag.identifier);
            if (!isSame(kind, _x509)) continue;
            certificates.add(certificate.read(0xa0).value(Tag.octetString));
        }
      }
    }
    return Pkcs12._(certificates, key);
  }

  /// The last number of the kind of the next content, and what it holds.
  static (int, DerReader) _contentOf(DerReader parts) {
    final id = parts.value(Tag.identifier);
    if (!isBelow(id, _kinds)) throw _unknown;
    return (id.last, parts.read(0xa0));
  }

  static DerReader _listIn(Uint8List bytes) =>
      DerReader(derOf(bytes)).read(Tag.sequence);

  /// [RFC 5652, 8](https://www.rfc-editor.org/rfc/rfc5652#section-8)
  static Uint8List _opened(DerReader parts, Password password) {
    parts.integer();
    final content = parts.read(Tag.sequence)..value(Tag.identifier);
    final algorithm = content.read(Tag.sequence);
    if (content.tag == 0x80) {
      return password.open(algorithm, content.value(0x80));
    }
    // The tag hides that this is a string of bytes, which can have parts.
    final strings = content.read(0xa0), data = BytesBuilder();
    while (!strings.isEmpty) {
      data.add(strings.value(Tag.octetString));
    }
    return password.open(algorithm, data.takeBytes());
  }

  static Hash Function() _hashOf(Uint8List id) {
    if (isSame(id, const [0x2b, 14, 3, 2, 26])) return Sha1.new;
    if (!isBelow(id, const [0x60, 0x86, 0x48, 1, 0x65, 3, 4, 2])) {
      throw _unknown;
    }
    return switch (id.last) {
      1 => Sha256.new,
      2 => Sha512.sha384,
      3 => Sha512.new,
      _ => throw _unknown,
    };
  }

  static const _unknown = TlsFailure(
    .internalError,
    'The file is protected in a way that is not known.',
  );

  /// The identifiers of the kinds of contents start so, and those of what
  /// a list holds.
  static const _kinds = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 7];
  static const _data = 1;
  static const _encryptedData = 6;
  static const _bags = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 12, 10, 1];

  /// A certificate as TLS uses it.
  static const _x509 = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 9, 22, 1];
}
