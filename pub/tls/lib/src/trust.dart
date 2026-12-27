/// Whom to trust, by the rules of
/// [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280#section-6).
library;

import 'certificate.dart';
import 'der.dart';
import 'failure.dart';
import 'names.dart';

/// Why [leaf] is not to be trusted as the certificate of the server [host] at
/// the time [now], in microseconds since 1970, or null if it is, because one of
/// [roots] vouches for it, possibly through some of [others].
///
/// The server sent [leaf] and [others], so none of it is trusted. Neither their
/// number nor what they hold makes this take long. Nothing asks whether a
/// certificate was revoked.
TlsFailure? judgeServer(
  Certificate leaf,
  List<Certificate> others,
  List<Certificate> roots, {
  required String host,
  required int now,
}) {
  final failure = judgeItself(leaf, host);
  if (failure != null) return failure;
  return _Search(others, roots, now, isForServer: true).judge(leaf);
}

/// Why [leaf] is not to be trusted as the certificate of a client, as
/// [judgeServer] tells it for a server. Whose it is, the caller has to see.
TlsFailure? judgeClient(
  Certificate leaf,
  List<Certificate> others,
  List<Certificate> roots, {
  required int now,
}) =>
    judgeItself(leaf, null) ??
    _Search(others, roots, now, isForServer: false).judge(leaf);

/// What is wrong with [leaf] as the certificate of the server [host], or as that
/// of a client if that is null, whoever vouches for it.
TlsFailure? judgeItself(Certificate leaf, String? host) {
  if (host != null && !includesHost(leaf.names, host)) {
    final isAscii = host.codeUnits.every((unit) => unit < 128);
    return TlsFailure(
      .badCertificate,
      isAscii
          ? 'The certificate is not for $host.'
          : 'The name $host has to be given as DNS has it, with xn--.',
    );
  }
  if (!leaf.maySign) {
    return const TlsFailure(
      .unsupportedCertificate,
      'The key of the certificate is not for signatures.',
    );
  }
  if (leaf.key == null) {
    return const TlsFailure(
      .unsupportedCertificate,
      'The key of the certificate is weak or not known.',
    );
  }
  return null;
}

/// The search for a path from a certificate to a root.
final class _Search(
  final List<Certificate> _others,
  final List<Certificate> _roots,
  int now, {

  /// Whether the first certificate has to be that of a server, or else of
  /// a client.
  required final bool _isForServer,
}) {
  /// The seconds since 1970. A certificate holds in all of its last one.
  final int _now = (now - now % 1000000) ~/ 1000000;

  /// How many certificates may lie between the first one and a root.
  static const _longest = 6;

  /// How many signatures to check, and how many bytes of names to compare.
  /// Certificates that sign each other have more paths than anybody can follow.
  var _signatures = 100, _nameBytes = 1 << 24;

  /// Why the longest path so far, which has [_reached] certificates, goes no
  /// further.
  var _failure = const TlsFailure(
    .unknownCa,
    'No trusted root signed the certificate.',
  );
  var _reached = 0;

  TlsFailure? judge(Certificate leaf) {
    final failure = _judge(leaf);
    if (failure != null) return failure;
    // Somebody may trust the certificate of a server itself.
    if (_roots.any((root) => isSame(root.bytes, leaf.bytes))) return null;
    return _follow([leaf]) ? null : _failure;
  }

  /// Whether a root vouches for the last of [path].
  ///
  /// The name of a signer has the same bytes in its own certificate and in those
  /// that it signs, by section 4.1.2.6 of RFC 5280. Section 7.1 would also find
  /// signers that do not keep to that.
  bool _follow(List<Certificate> path) {
    final issuer = path.last.issuer;
    for (final root in _roots) {
      if (isSame(root.subject, issuer) && _vouches(root, path)) {
        return true;
      }
    }
    if (path.length > _longest) return false;
    for (final other in _others) {
      if (_signatures <= 0 || _nameBytes < 0) return false;
      if (!isSame(other.subject, issuer) || _has(path, other)) continue;
      if (_vouches(other, path) && _follow([...path, other])) return true;
    }
    return false;
  }

  /// Whether [certificate] has the name and the key of one between the first of
  /// [path] and a root. A path that comes to them again has a shorter one with
  /// fewer limits.
  static bool _has(List<Certificate> path, Certificate certificate) => path
      .skip(1)
      .any(
        (known) =>
            isSame(known.subject, certificate.subject) &&
            isSame(known.keyInformation, certificate.keyInformation),
      );

  /// Whether [signer] signed the last of [path], and may have.
  bool _vouches(Certificate signer, List<Certificate> path) {
    final failure =
        _judge(signer) ??
        _judgeSigner(signer, path) ??
        _judgeSignature(signer, path.last);
    if (failure == null) return true;
    if (path.length > _reached) {
      _reached = path.length;
      _failure = failure;
    }
    return false;
  }

  /// What is wrong with [certificate] by itself.
  TlsFailure? _judge(Certificate certificate) {
    if (certificate.asksForUnknown) {
      return const TlsFailure(
        .unsupportedCertificate,
        'A certificate asks for something that is not known.',
      );
    }
    if (_now < certificate.start) {
      return const TlsFailure(
        .certificateExpired,
        'A certificate is not valid yet.',
      );
    }
    if (_now > certificate.end) {
      return const TlsFailure(
        .certificateExpired,
        'A certificate has expired.',
      );
    }
    if (!(_isForServer ? certificate.isForServers : certificate.isForClients)) {
      return TlsFailure(
        .unsupportedCertificate,
        'A certificate is not for ${_isForServer ? 'servers' : 'clients'}.',
      );
    }
    return null;
  }

  /// Why [signer] may not have signed the last of [path], or null if it may.
  TlsFailure? _judgeSigner(Certificate signer, List<Certificate> path) {
    if (!signer.isAuthority || !signer.maySignCertificates) {
      return const TlsFailure(
        .badCertificate,
        'A certificate is signed by one that may not sign.',
      );
    }
    if (signer.pathLength case final length?) {
      final between = path.skip(1).where((other) => !other.isSelfIssued);
      if (between.length > length) {
        return const TlsFailure(
          .badCertificate,
          'More certificates follow each other than one of them allows.',
        );
      }
    }
    final constraints = signer.constraints;
    if (constraints == null) return null;
    for (final (i, certificate) in path.indexed) {
      if (i > 0 && certificate.isSelfIssued) continue;
      if (_nameBytes < 0 || !_isAllowed(certificate, constraints)) {
        return const TlsFailure(
          .badCertificate,
          'A certificate has a name that its signer may not give.',
        );
      }
    }
    return null;
  }

  /// Whether [certificate] may have its names, by [constraints].
  bool _isAllowed(Certificate certificate, NameConstraints constraints) {
    final names = _namesOf(certificate);
    _nameBytes -= constraints.workFor(names);
    return _nameBytes >= 0 && constraints.allow(names);
  }

  /// All names of [certificate] that may be limited.
  static List<GeneralName> _namesOf(Certificate certificate) {
    final names = [...certificate.names], subject = certificate.subject;
    final parts = DerReader(subject).read(Tag.sequence);
    if (parts.isEmpty) return names;
    names.add(.new(GeneralName.directory, subject));
    if (certificate.names.isNotEmpty) return names;
    // Old certificates have an address for mail there.
    while (!parts.isEmpty) {
      final attributes = parts.read(Tag.set);
      while (!attributes.isEmpty) {
        final attribute = attributes.read(Tag.sequence);
        if (!isSame(attribute.value(Tag.identifier), _email)) continue;
        names.add(.new(GeneralName.email, attribute.value(attribute.tag)));
      }
    }
    return names;
  }

  /// Why the signature of [signer] on [certificate] does not count, or null if
  /// it does.
  TlsFailure? _judgeSignature(Certificate signer, Certificate certificate) {
    final algorithm = certificate.algorithm, key = signer.key;
    if (algorithm == null) {
      return const TlsFailure(
        .badCertificate,
        'A certificate is signed in a way that is weak or not known.',
      );
    }
    if (key == null) {
      return const TlsFailure(
        .unsupportedCertificate,
        'A certificate is signed with a key that is weak or not known.',
      );
    }
    if (_signatures-- <= 0) {
      return const TlsFailure(.badCertificate, 'Too many certificates.');
    }
    return key.verify(algorithm, certificate.signed, certificate.signature)
        ? null
        : const TlsFailure(
            .badCertificate,
            'The signature of a certificate is wrong.',
          );
  }
}

const _email = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 9, 1];
