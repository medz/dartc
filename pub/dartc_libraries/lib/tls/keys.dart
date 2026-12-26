part of 'tls.dart';

/// A private key of a program.
///
/// Only programs that load one have such an object, so that the others go
/// without what signs with it.
final class const TlsKey(
  /// The key in the format of PKCS #8, PKCS #1 or SEC 1.
  final Uint8List der,
) {
  own.TlsIdentity _identify(List<Uint8List> chain) => .der(chain, der);
}

/// A private key without the wrapping of PKCS #8, for the libraries of the
/// system.
final class _PrivateKey._(
  final bool isRsa,

  /// The structure of PKCS #1 or SEC 1.
  final _Der _key,
) {
  static const _rsa = '1.2.840.113549.1.1.1';
  static const _elliptic = '1.2.840.10045.2.1';

  /// Reads PKCS #8, PKCS #1 or SEC 1.
  factory(Uint8List data) {
    final der = _Der(data);
    if (der[1].tag == _Der.sequence) {
      // The version, the algorithm and the key.
      final algorithm = der[1][0].name;
      if (algorithm != _rsa && algorithm != _elliptic) {
        throw const TlsFailure('Unknown kind of private key');
      }
      return ._(algorithm == _rsa, _Der(der[2].contents));
    }
    return ._(der[1].tag == _Der.integer, der);
  }

  Uint8List get _data => _key.whole;

  /// The number of a key for an elliptic curve.
  Uint8List get _secret => _key[1].contents;
}

/// The first private key in [file], which is in the text of PEM, and which
/// [password] may protect.
TlsKey keyIn(Uint8List file, String password) =>
    TlsKey(_OwnSession.run(() => own.keyIn(file, password)));

/// The certificates and the key in [file], which is of PKCS #12.
(List<Uint8List>, TlsKey?) readBundle(Uint8List file, String password) {
  final bundle = _OwnSession.run(() => own.Pkcs12.read(file, password));
  final key = bundle.key;
  return (bundle.certificates, key == null ? null : TlsKey(key));
}
