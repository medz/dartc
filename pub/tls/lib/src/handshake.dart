/// What the handshakes of both versions have in common.
library;

import 'dart:math' show Random;
import 'dart:typed_data';

import 'certificate.dart';
import 'channel.dart';
import 'cipher_suite.dart';
import 'failure.dart';
import 'hello.dart';
import 'identity.dart';
import 'message.dart';
import 'public_key.dart';
import 'signature.dart';
import 'transcript.dart';

/// Where a connection is.
enum TlsState() {
  /// Both sides still agree on keys.
  shaking,

  /// The other side has shown that it has the key of its certificate. Nothing
  /// goes on before somebody says whether that is the side that was meant.
  judging,

  /// Texts go both ways.
  open,

  /// Something went wrong, and nothing goes on.
  failed,
}

/// What a side does after the server chose [suite].
abstract base class Handshake(
  final Channel channel,
  final Transcript said,
  final CipherSuite suite, {

  /// Gets each secret with its name, for those who want to read along.
  required final void Function(String label, Uint8List secret) log,

  /// Who this side is, if it tells that.
  required final TlsIdentity? identity,
  required final Random random,

  /// The protocol that the server chose of those that the client may speak.
  var Uint8List? protocol,
}) {
  /// The certificates of the other side, its own first.
  var certificates = const <Uint8List>[];
  late final Certificate leaf;

  TlsState get state;

  /// Takes the next [message] of the other side.
  void take(Uint8List message);

  /// Takes [content] of a record that says that the keys change.
  void takeChange(Uint8List content) => throw unexpected;

  /// Goes on with a side that is to be trusted.
  void accept();

  /// Sees to it that the key of this side is good for one more text.
  void prepareText();

  /// Overwrites the secrets.
  void clear();

  /// Says a message with [content].
  void say(int type, List<int> content) {
    final bytes = message(type, content);
    said.add(bytes);
    channel.sendMessage(bytes);
  }

  /// Keeps the [found] certificates.
  void keepCertificates(List<Uint8List> found) {
    leaf = Certificate(found.first);
    certificates = found;
  }

  /// Those of [certificates] that may help to judge the first one.
  List<Certificate> get others {
    final all = <Certificate>[];
    for (final bytes in certificates.skip(1)) {
      try {
        all.add(Certificate(bytes));
      } on TlsFailure {
        // Another path may do without it.
      }
    }
    return all;
  }

  /// What this side says to show that it has its key: the signature of
  /// [content].
  List<int> proofOf((int, SignatureAlgorithm) kind, Uint8List content) => [
    ...field(2, kind.$1),
    ...sized(2, identity!.key.sign(kind.$2, content, random)),
  ];

  /// The key by which the other side has to sign.
  PublicKey get signerKey {
    final key = leaf.key;
    if (key != null && leaf.maySign) return key;
    throw const TlsFailure(
      .unsupportedCertificate,
      'The key of the certificate is weak, not known or not for signatures.',
    );
  }

  /// What makes no sense, although each field of a message does.
  static const wrong = TlsFailure(
    .illegalParameter,
    'The other side said something that makes no sense.',
  );
}

/// What only a client does.
base mixin OfClient on Handshake {
  ClientHello get hello;

  /// Which kinds of signatures the server takes from the client, if it wants to
  /// know who that is.
  Uint8List? wanted;

  /// Takes what the server answers to [hello]. Besides that it may say what is
  /// in [others].
  void takeExtensions(Map<int, Uint8List> extensions, List<int> others) {
    hello.check(extensions, [
      Extension.serverName,
      Extension.protocols,
      ...others,
    ]);
    if (extensions[Extension.serverName]?.isNotEmpty ?? false) {
      throw malformedMessage;
    }
    if (extensions[Extension.protocols] case final bytes?) {
      protocol = hello.chosenProtocol(bytes);
    }
  }

  @override
  void keepCertificates(List<Uint8List> found) =>
      found.isEmpty ? throw malformedMessage : super.keepCertificates(found);

  /// The kind of signature by which the client shows who it is, or null if it
  /// does not, because it has no certificate or none that the server takes.
  (int, SignatureAlgorithm)? kindOfProof({required bool isOld}) =>
      switch ((identity, wanted)) {
        (final identity?, final wanted?) => kindFor(
          identity.key,
          wanted,
          isOld: isOld,
        ),
        _ => null,
      };
}

/// What only a server does.
base mixin OfServer on Handshake {
  /// Whom the server asks for, or null if it does not ask who the client is.
  ClientWish? get wish;

  /// Takes the certificates that the client [found] for the server, and tells
  /// whether there are any. The [refusal] is what the server says if it needs
  /// one.
  bool takeCertificates(List<Uint8List> found, Alert refusal) {
    if (found.isNotEmpty) {
      keepCertificates(found);
      return true;
    }
    if (!wish!.isRequired) return false;
    throw TlsFailure(refusal, 'The client does not say who it is.');
  }
}

/// How a server asks who the client is.
final class ClientWish({
  /// Whether nothing goes on with a client that does not tell.
  required final bool isRequired,

  /// The encoded names of those who may vouch for the client, or none if anybody
  /// may.
  required final List<Uint8List> authorities,
});
