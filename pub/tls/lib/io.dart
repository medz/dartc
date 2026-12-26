/// TLS over the sockets of `dart:io`.
library;

export 'src/failure.dart' show Alert, TlsFailure;
export 'src/identity.dart' show TlsIdentity;
export 'src/roots.dart' show TlsRoots;
export 'src/server_socket.dart' show TlsServerSocket;
export 'src/socket.dart' show BadCertificate, TlsSocket;
export 'src/system_roots.dart' show systemRoots;
