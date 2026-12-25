/// What the handshakes of both versions have in common.
library;

import 'dart:typed_data';

import 'certificate.dart';
import 'channel.dart';
import 'cipher_suite.dart';
import 'failure.dart';
import 'hello.dart';
import 'message.dart';
import 'public_key.dart';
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
}) {
  /// The protocol that the server chose of those that the client may speak.
  Uint8List? protocol;

  /// The certificates of the server, its own first.
  var certificates = const <Uint8List>[];
  late final Certificate leaf;

  /// Whether the server wants to know who the client is.
  var isAsked = false;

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
