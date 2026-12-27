/// Whether the system trusts the other side, where only the system can tell.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'apple_trust.dart';
import 'certificate.dart';
import 'connection.dart';
import 'failure.dart';
import 'roots.dart';
import 'system_roots.dart';
import 'trust.dart';
import 'windows_trust.dart';

/// Whether the system does not keep whom it trusts in files. It then decides
/// itself, by what its users and its maker say about each certificate.
bool get systemJudges =>
    Platform.isMacOS || Platform.isIOS || Platform.isWindows;

/// Why the system does not trust the other side that [side] judges, or null if it
/// does. That takes a future if the system has to ask others first.
///
/// Those in [others] may vouch for the other side too.
FutureOr<TlsFailure?> judgeAsSystem(
  TlsConnection side, {
  required DateTime now,
  TlsRoots? others,
}) => judgeAsSystemAt(side, now.microsecondsSinceEpoch, others: others);

/// As [judgeAsSystem], where [now] is in microseconds since 1970.
FutureOr<TlsFailure?> judgeAsSystemAt(
  TlsConnection side,
  int now, {
  TlsRoots? others,
}) {
  if (!systemJudges) {
    final more = others?.certificates ?? const [];
    return side.judgeAt(TlsRoots([...more, ...rootsInFiles()]), now);
  }
  if (others != null && side.judgeAt(others, now) == null) return null;
  return judgeBySystem(
    side.certificates,
    host: side is TlsClient ? side.host : null,
    now: now,
  );
}

/// Why the system does not trust the server [host] with [certificates], its own
/// first, at the time [now], in microseconds since 1970, or null if it does.
/// Without a [host], they are those of a client.
///
/// That takes a future if the system has to ask others first.
FutureOr<TlsFailure?> judgeBySystem(
  List<Uint8List> certificates, {
  required String? host,
  required int now,
}) {
  final leaf = Certificate(certificates.first);
  final failure = judgeItself(leaf, host);
  if (failure != null) return failure;
  if (leaf.algorithm == null) {
    return const TlsFailure(
      .badCertificate,
      'The certificate is signed in a way that cannot be trusted.',
    );
  }
  final chain = [leaf.bytes, ...certificates.skip(1).where(_isKnown)];
  final name = host != null && host.endsWith('.')
      ? host.substring(0, host.length - 1)
      : host;
  return Platform.isWindows
      ? judgeByWindows(chain, name, now)
      : judgeByApple(chain, name, now);
}

/// Whether the key and the signature of [certificate] are of kinds that can be
/// trusted.
///
/// Windows has taken one with a curve of its own for a root that it knows, by
/// [CVE-2020-0601](https://nvd.nist.gov/vuln/detail/CVE-2020-0601).
bool _isKnown(Uint8List certificate) {
  try {
    final Certificate(:key, :algorithm) = Certificate(certificate);
    return key != null && algorithm != null;
  } on TlsFailure {
    return false;
  }
}
