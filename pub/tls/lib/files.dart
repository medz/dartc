/// What files of certificates and keys hold, as bytes. `TlsIdentity` and
/// `TlsRoots` read most of them on their own.
library;

export 'src/pem.dart' show keyIn;
export 'src/pkcs12.dart' show Pkcs12;
