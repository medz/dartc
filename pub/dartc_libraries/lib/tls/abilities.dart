part of 'tls.dart';

enum TlsVersion(final String _name) {
  tls12('TLS 1.2'),
  tls13('TLS 1.3');

  @override
  String toString() => _name;
}

/// What a library does for one side of a connection over a stream of bytes, with
/// TLS 1.2 or later. All of them take the roots of the system and of the
/// program, check the name of a server and use a certificate of this side.
final class const TlsAbilities(
  final String library, {
  required final TlsVersion newest,

  /// Whether the two sides can choose a protocol.
  final bool choosesProtocol = false,

  /// The versions whose keys it tells.
  final Set<TlsVersion> logged = const {},
}) {
  /// Those among [all] with the newest version that have what a connection
  /// needs. The first is best among equal ones.
  ///
  /// The log of keys has no say in this. If it did, asking for it could make a
  /// connection weaker.
  static TlsAbilities best(
    Iterable<TlsAbilities> all,
    TlsIdentity identity,
    TlsRequest request,
  ) {
    TlsAbilities? best;
    final failures = <String>[];
    for (final abilities in all) {
      if (abilities._lack(identity, request) case final lack?) {
        failures.add('${abilities.library} has no $lack');
      } else if (best == null || abilities.newest.index > best.newest.index) {
        best = abilities;
      }
    }
    if (best == null) {
      throw TlsFailure(
        failures.isEmpty ? 'The system has no TLS' : failures.join(', '),
      );
    }
    if (request.keyLog == null) return best;
    for (final version in TlsVersion.values) {
      if (version == .tls12 && identity.needsTls13) continue;
      if (version.index > best.newest.index) break;
      if (!best.logged.contains(version)) {
        throw TlsFailure('${best.library} does not tell the keys of $version');
      }
    }
    return best;
  }

  String? _lack(TlsIdentity identity, TlsRequest request) {
    if (identity.needsTls13 && newest != .tls13) {
      return 'TLS 1.3${request.isServer ? ' for servers' : ''}';
    }
    if (request.protocols.isNotEmpty && !choosesProtocol) {
      return 'choice of a protocol for ${request.isServer ? 'servers' : 'clients'}';
    }
    return null;
  }
}
