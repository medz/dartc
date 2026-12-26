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

  /// The server has shown that it has the key of its certificate. Nothing goes
  /// on before somebody says whether that is the server that was meant.
  judging,

  /// Texts go both ways.
  open,

  /// Something went wrong, and nothing goes on.
  failed,
}

/// The part of a client after the server chose [suite].
abstract base class Handshake(
  final Channel channel,
  final Transcript said,
  final ClientHello hello,
  final CipherSuite suite, {

  /// Gets each secret with its name, for those who want to read along.
  required final void Function(String label, Uint8List secret) log,

  /// Who the client is, if it tells the servers that ask.
  required final TlsIdentity? identity,
  required final Random random,
}) {
  /// The protocol that the server chose of those that the client may speak.
  Uint8List? protocol;

  /// The certificates of the server, its own first.
  var certificates = const <Uint8List>[];
  late final Certificate leaf;

  /// Which kinds of signatures the server takes from the client, if it wants to
  /// know who that is.
  Uint8List? wanted;

  TlsState get state;

  /// Takes the next [message] of the server.
  void take(Uint8List message);

  /// Takes [content] of a record that says that the keys change.
  void takeChange(Uint8List content) => throw unexpected;

  /// Goes on with a server that is to be trusted.
  void accept();

  /// Sees to it that the key of this side is good for one more text.
  void prepareText();

  /// Overwrites the secrets.
  void clear();

  /// Takes what the server answers to [hello]. Besides that it may say what is
  /// in [others].
  void takeExtensions(Map<int, Uint8List> extensions, Set<int> others) {
    hello.check(extensions, {
      Extension.serverName,
      Extension.protocols,
      ...others,
    });
    if (extensions[Extension.serverName]?.isNotEmpty ?? false) {
      throw malformedMessage;
    }
    if (extensions[Extension.protocols] case final bytes?) {
      protocol = hello.chosenProtocol(bytes);
    }
  }

  /// Keeps the [found] certificates.
  void keepCertificates(List<Uint8List> found) {
    if (found.isEmpty) throw malformedMessage;
    leaf = Certificate(found.first);
    certificates = found;
  }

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

  /// What the client says to show that it has its key: the signature of
  /// [content].
  List<int> proofOf((int, SignatureAlgorithm) kind, Uint8List content) => [
    ...field(2, kind.$1),
    ...sized(2, identity!.key.sign(kind.$2, content, random)),
  ];

  /// The key by which the server has to sign.
  PublicKey get signerKey {
    final key = leaf.key;
    if (key != null && leaf.maySign) return key;
    throw const TlsFailure(
      .unsupportedCertificate,
      'The key of the server is weak, not known or not for signatures.',
    );
  }
}
