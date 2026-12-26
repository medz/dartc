/// Whether the system trusts a server, where only the system can tell.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'apple_trust.dart';
import 'certificate.dart';
import 'client.dart';
import 'failure.dart';
import 'roots.dart';
import 'system_roots.dart';
import 'trust.dart';
import 'windows_trust.dart';

/// Whether the system does not keep whom it trusts in files. It then decides
/// itself, by what its users and its maker say about each certificate.
bool get systemJudges =>
    Platform.isMacOS || Platform.isIOS || Platform.isWindows;

/// Why the system does not trust the server that [client] judges, or null if it
/// does. That takes a future if the system has to ask others first.
///
/// Those in [others] may vouch for the server too.
FutureOr<TlsFailure?> judgeAsSystem(
  TlsClient client, {
  required DateTime now,
  TlsRoots? others,
}) {
  if (!systemJudges) {
    // Reading them again for each connection would take as long as the rest.
    final own = _filed, more = others?.certificates ?? const [];
    return client.judge(TlsRoots([...more, ...own]), now: now);
  }
  if (others != null && client.judge(others, now: now) == null) return null;
  return judgeBySystem(client.certificates, host: client.host, now: now);
}

final _filed = rootsInFiles(Platform.environment);

/// Why the system does not trust the server [host] with [certificates], its own
/// first, at the time [now], or null if it does.
///
/// That takes a future if the system has to ask others first.
FutureOr<TlsFailure?> judgeBySystem(
  List<Uint8List> certificates, {
  required String host,
  required DateTime now,
}) {
  final leaf = Certificate(certificates.first);
  final failure = judgeServerItself(leaf, host);
  if (failure != null) return failure;
  if (leaf.algorithm == null) {
    return const TlsFailure(
      .badCertificate,
      'The certificate is signed in a way that cannot be trusted.',
    );
  }
  final chain = [leaf.bytes, ...certificates.skip(1).where(_isKnown)];
  final name = host.endsWith('.') ? host.substring(0, host.length - 1) : host;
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
