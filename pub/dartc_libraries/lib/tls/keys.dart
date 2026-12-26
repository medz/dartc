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

/// The first private key in [file], which is in the text of PEM, and which
/// [password] may protect.
TlsKey keyIn(Uint8List file, String password) =>
    TlsKey(_run(() => own.keyIn(file, password)));

/// The certificates and the key in [file], which is of PKCS #12.
(List<Uint8List>, TlsKey?) readBundle(Uint8List file, String password) {
  final bundle = _run(() => own.Pkcs12.read(file, password));
  final key = bundle.key;
  return (bundle.certificates, key == null ? null : TlsKey(key));
}
