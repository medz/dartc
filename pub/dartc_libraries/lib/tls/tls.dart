/// Secure connections with the libraries of the system: Network.framework and
/// Secure Transport on macOS, OpenSSL on Linux and Schannel on Windows. Clients on
/// Android use `package:tls`, since that system has none for programs. All work
/// on memory, so that others move the bytes.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_libraries/bytes.dart';
import 'package:dartc_libraries/digests.dart';
import 'package:dartc_libraries/mailbox.dart';
import 'package:dartc_libraries/primitives.dart' hide own;
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/core_foundation.dart' as cf;
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart'
    show errorMessage, fillRandom, keepMemory, parseAddress, textAt, wideText;
import 'package:tls/system.dart' as own;
import 'package:tls/tls.dart' as own;

part 'abilities.dart';
part 'certificate.dart';
part 'ciphers.dart';
part 'common_crypto.dart';
part 'der.dart';
part 'keys.dart';
part 'memory_transport.dart';
part 'network_events.dart';
part 'network_framework.dart';
part 'network_functions.dart';
part 'openssl.dart';
part 'openssl_functions.dart';
part 'own.dart';
part 'schannel.dart';
part 'schannel_identity.dart';
part 'secure_transport.dart';
part 'secure_transport_functions.dart';
part 'security.dart';
part 'security_functions.dart';
part 'windows_calls.dart';
part 'windows_crypto.dart';

/// Why there is no secure connection, or why a key or certificate is of no use.
final class const TlsFailure(
  final String message, {

  /// What the library says, with its number for it.
  final String reason = '',
  final int code = 0,

  /// Whether the certificate of the other side is not trusted.
  final bool isDistrust = false,
}) implements Exception;

/// What a side of a connection has and trusts.
final class TlsIdentity({
  /// The certificate of this side and those that lead to an authority.
  final List<Uint8List> chain = const [],

  /// The private key in DER, or null.
  final Uint8List? key,

  /// The certificates to trust besides those of the system, which only count
  /// with [withSystemRoots].
  final List<Uint8List> trusted = const [],
  final bool withSystemRoots = false,

  /// Whose certificates a server asks for.
  final List<Uint8List> authorities = const [],
  final bool needsTls13 = false,
  final bool allowsRenegotiation = false,
}) {
  /// What each library made of this for its first connection.
  final _native = <TlsLibrary, Object>{};
}

/// What is special about one connection.
final class TlsRequest({
  /// The name or address of the server, or null for the side of the server.
  final String? host,
  final List<String> protocols = const [],

  /// Decides about a certificate that is not trusted.
  final bool Function(Uint8List certificate)? acceptsAnyway,

  /// Takes the lines of the key log.
  final void Function(String line)? keyLog,

  // For the side of the server.
  final bool requestsCertificate = false,
  final bool requiresCertificate = false,
}) {
  bool get isServer => host == null;

  /// What [acceptsAnyway] threw. The library rejects the certificate then, as
  /// it may wait for the answer in a call of the system.
  (Object, StackTrace)? thrown;

  /// Whether the program accepts a [certificate] that is not trusted.
  bool _accepts(Uint8List certificate) {
    try {
      return acceptsAnyway?.call(certificate) ?? false;
    } catch (error, trace) {
      thrown = (error, trace);
      return false;
    }
  }
}

/// A library of the system, or [_Own].
abstract final class TlsLibrary() {
  /// Those that this system has.
  static final List<TlsLibrary> all = _prefersOwn || !isDarwin && isMobile
      ? [_Own(), ..._ofSystem()]
      : _ofSystem();

  static List<TlsLibrary> _ofSystem() => isDarwin
      ? [?_NetworkFramework.load(), _SecureTransport()]
      : isWindows
      ? [_Schannel()]
      : [?OpenSsl.load()];

  /// Whether clients use `package:tls` where the system has a library too.
  static const _prefersOwn = bool.fromEnvironment('dartc.tls.own');

  /// Reads keys and certificates.
  static TlsLibrary get instance =>
      all.where((library) => library is! _Own).firstOrNull ??
      (throw const TlsFailure('The system has no TLS'));

  /// The library that has what a connection needs, which keeps it whatever
  /// happens.
  static TlsLibrary choose(TlsIdentity identity, TlsRequest request) {
    final libraries = {
      for (final library in all)
        if (library is! _Own || identity.key == null)
          ?library.abilities(isServer: request.isServer): library,
    };
    return libraries[TlsAbilities.best(libraries.keys, identity, request)]!;
  }

  /// What it can do for that side of a connection, or null if nothing.
  TlsAbilities? abilities({required bool isServer});

  /// The key in [pem], which is encrypted with [password].
  Uint8List decryptKey(PemPart pem, String password);

  /// The certificates and the key of PKCS #12.
  (List<Uint8List>, Uint8List?) readBundle(Uint8List data, String password);

  /// Begins a connection, for which it has the abilities.
  TlsSession open(TlsIdentity identity, TlsRequest request) => _connect(
    identity,
    identity._native[this] ??= _prepare(identity),
    request,
  );

  Object _prepare(TlsIdentity identity);
  TlsSession _connect(TlsIdentity identity, Object native, TlsRequest request);
}

/// What [create] writes to a pointer that it gets the address of.
int _written(void Function(int place) create) {
  store64(_result, 0);
  create(_result);
  return loadInt64(_result);
}

// An object could move when [create] looks a function up.
final _result = keepMemory(8);

/// One side of a connection.
abstract base class TlsSession() {
  /// Called when a library that works on threads of its own went on.
  void Function()? onProgress;

  /// Whether the library still works on what it was given to write, on the end
  /// or on closing, and calls [onProgress] when it is done.
  bool get isBusy => false;

  /// Takes what the other side sent. Nobody else may change [data] any more.
  void receive(Uint8List data);

  /// The other side sends no more.
  void receiveEnd();

  /// Whether the other side ended without saying so, as far as the library
  /// tells. Then somebody else may have cut the connection.
  bool get wasCut => false;

  /// What to send to the other side, or null.
  Uint8List? takeOutput();

  /// Goes on until the connection is there, or needs more from the other side.
  /// Gives whether it is there.
  bool shakeHands();

  /// Gives the other side's data, an empty list if it needs more for that, or
  /// null at its end.
  Uint8List? read(int most);

  /// Encrypts all bytes.
  void write(Uint8List data);

  /// Tells the other side that nothing more comes, where that still lets this
  /// side read.
  void end();

  /// Gives the memory back. While this [isBusy] there can still be output.
  void close();

  /// The certificate of the other side.
  Uint8List? get certificate;

  /// The protocol that both sides chose.
  String? get protocol;
}
