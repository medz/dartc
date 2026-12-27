/// Secure connections with `package:tls`, which work on memory, so that others
/// move the bytes.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_libraries/primitives.dart' show wallMicroseconds;
import 'package:tls/files.dart' as own;
import 'package:tls/system.dart' as own;
import 'package:tls/tls.dart' as own;

part 'certificate.dart';
part 'der.dart';
part 'keys.dart';
part 'session.dart';

/// Why there is no secure connection, or why a key or certificate is of no use.
final class const TlsFailure(
  final String message, {

  /// Whether the certificate of the other side is not trusted.
  final bool isDistrust = false,
}) implements Exception;

/// Does [action] with the failures of this library.
T _run<T>(T Function() action) {
  try {
    return action();
  } on own.TlsFailure catch (failure) {
    throw TlsFailure(failure.message);
  }
}

/// What a side of a connection has and trusts.
final class TlsIdentity({
  /// The certificate of this side and those that lead to an authority, in any
  /// order.
  final List<Uint8List> chain = const [],

  /// The private key, or null.
  final TlsKey? key,

  /// The certificates to trust besides those of the system, which only count
  /// with [withSystemRoots].
  final List<Uint8List> trusted = const [],
  final bool withSystemRoots = false,

  /// Whose certificates a server asks for.
  final List<Uint8List> authorities = const [],
  final bool needsTls13 = false,
}) {
  late final _roots = own.TlsRoots.der(trusted);
  late final _authorities = own.TlsRoots.der(authorities);
  late final own.TlsIdentity? _self = chain.isEmpty
      ? null
      : key?._identify(chain);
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
  /// What [acceptsAnyway] threw. The certificate is rejected then.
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
