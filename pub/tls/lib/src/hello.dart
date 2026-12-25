/// The first message of each side.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.2)
library;

import 'dart:math';
import 'dart:typed_data';

import 'cipher_suite.dart';
import 'der.dart';
import 'failure.dart';
import 'key_exchange.dart';
import 'message.dart';
import 'signature.dart';

/// The numbers of extensions.
abstract final class Extension() {
  static const serverName = 0;
  static const supportedGroups = 10;
  static const signatureAlgorithms = 13;
  static const protocols = 16;
  static const supportedVersions = 43;
  static const cookie = 44;
  static const keyShare = 51;
}

const _version12 = 0x0303, _version13 = 0x0304;

/// What a client asks for.
final class ClientHello(
  Random random, {

  /// The name of the server in DNS, if it has one.
  final String? domain,

  /// The names of what the client may speak in the connection, the best first.
  final List<Uint8List> protocols = const [],
}) {
  final Uint8List random = randomBytes(random, 32);

  /// Nothing uses it any more, but devices between both sides expect it.
  /// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#appendix-E.4)
  final _session = randomBytes(random, 32);

  /// What the server may answer to, by the numbers of extensions. It may ask
  /// for a cookie without an offer.
  late final _offered = {
    Extension.cookie,
    if (domain != null) Extension.serverName,
    Extension.supportedGroups,
    Extension.signatureAlgorithms,
    if (protocols.isNotEmpty) Extension.protocols,
    Extension.supportedVersions,
    Extension.keyShare,
  };

  /// The message with a key of [share], and with the [cookie] of a server that
  /// asked for it.
  Uint8List encode(KeyShare share, {Uint8List? cookie}) {
    List<int> extension(int type, List<int> content) => [
      ...field(2, type),
      ...sized(2, content),
    ];
    final suites = CipherSuite.values.where((suite) => suite.signer == null);
    return message(MessageType.clientHello, [
      ...field(2, _version12),
      ...random,
      ...sized(1, _session),
      ...sized(2, [for (final suite in suites) ...field(2, suite.code)]),
      // No compression, the only one there is.
      ...sized(1, [0]),
      ...sized(2, [
        if (domain case final domain?)
          ...extension(
            Extension.serverName,
            sized(2, [0, ...sized(2, domain.codeUnits)]),
          ),
        ...extension(
          Extension.supportedGroups,
          sized(2, [for (final group in Group.values) ...field(2, group.code)]),
        ),
        ...extension(
          Extension.signatureAlgorithms,
          sized(2, [for (final kind in signatureKinds) ...field(2, kind)]),
        ),
        if (protocols.isNotEmpty)
          ...extension(
            Extension.protocols,
            sized(2, [for (final name in protocols) ...sized(1, name)]),
          ),
        ...extension(
          Extension.supportedVersions,
          sized(1, field(2, _version13)),
        ),
        if (cookie != null) ...extension(Extension.cookie, sized(2, cookie)),
        ...extension(
          Extension.keyShare,
          sized(2, [...field(2, share.group.code), ...sized(2, share.public)]),
        ),
      ]),
    ]);
  }

  /// The one of [protocols] that the extension [bytes] of the server chooses.
  /// [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301#section-3.1)
  Uint8List chosenProtocol(Uint8List bytes) {
    final fields = FieldReader(bytes), names = fields.part(2);
    final chosen = names.list(1);
    names.close();
    fields.close();
    return protocols.firstWhere(
      (name) => isSame(name, chosen),
      orElse: () => throw const TlsFailure(
        .illegalParameter,
        'The server chose a protocol that nobody asked for.',
      ),
    );
  }

  /// Checks that a message of the server has only [extensions] that answer this
  /// one and are [allowed] in that message. A message that is no answer
  /// [ignoresOthers] that nobody knows.
  void check(
    Map<int, Uint8List> extensions,
    Set<int> allowed, {
    bool ignoresOthers = false,
  }) {
    for (final type in extensions.keys) {
      if (!_offered.contains(type)) {
        if (ignoresOthers) continue;
        throw const TlsFailure(
          .unsupportedExtension,
          'The server answers what nobody asked.',
        );
      }
      if (!allowed.contains(type)) {
        throw const TlsFailure(
          .illegalParameter,
          'The server says something at the wrong time.',
        );
      }
    }
  }
}

/// What the server chose.
final class ServerHello._(
  /// Whether it wants another [ClientHello] before it chooses a key.
  final bool asksAgain,
  final CipherSuite suite,
  final Map<int, Uint8List> _extensions,
) {
  /// Reads the answer [message] to [client].
  factory of(Uint8List message, ClientHello client) {
    final fields = FieldReader.of(message), version = fields.number(2);
    final random = fields.take(32), session = fields.list(1);
    final code = fields.number(2), compression = fields.number(1);
    final extensions = fields.isEmpty
        ? <int, Uint8List>{}
        : fields.extensions();
    fields.close();
    final chosen = extensions[Extension.supportedVersions];
    if (chosen == null) {
      throw const TlsFailure(
        .protocolVersion,
        'The server does not speak TLS 1.3.',
      );
    }
    final reader = FieldReader(chosen);
    if (reader.number(2) != _version13) {
      throw const TlsFailure(
        .illegalParameter,
        'The server chose a version of TLS that nobody asked for.',
      );
    }
    reader.close();
    if (version != _version12) {
      throw const TlsFailure(
        .protocolVersion,
        'The server mixes versions of TLS.',
      );
    }
    final suite = CipherSuite.values
        .where((suite) => suite.code == code && suite.signer == null)
        .firstOrNull;
    if (suite == null ||
        compression != 0 ||
        !isSame(session, client._session)) {
      throw const TlsFailure(
        .illegalParameter,
        'The server chose what nobody asked for.',
      );
    }
    final asksAgain = isSame(random, askAgain);
    client.check(extensions, {
      Extension.supportedVersions,
      Extension.keyShare,
      if (asksAgain) Extension.cookie,
    });
    return ServerHello._(asksAgain, suite, extensions);
  }

  /// The number of the group of the server, or of the one that it wants, and
  /// its part of the exchange.
  (int, Uint8List)? get share {
    final bytes = _extensions[Extension.keyShare];
    if (bytes == null) return null;
    final fields = FieldReader(bytes), code = fields.number(2);
    final public = asksAgain ? Uint8List(0) : fields.list(2);
    fields.close();
    return (code, public);
  }

  /// What the server wants to have back.
  Uint8List? get cookie {
    final bytes = _extensions[Extension.cookie];
    if (bytes == null) return null;
    final fields = FieldReader(bytes), cookie = fields.list(2);
    fields.close();
    if (cookie.isEmpty) throw malformedMessage;
    return cookie;
  }
}

/// What a server says at random when it asks for another [ClientHello]: the
/// SHA-256 of "HelloRetryRequest".
const askAgain = [
  ...[0xcf, 0x21, 0xad, 0x74, 0xe5, 0x9a, 0x61, 0x11],
  ...[0xbe, 0x1d, 0x8c, 0x02, 0x1e, 0x65, 0xb8, 0x91],
  ...[0xc2, 0xa2, 0x11, 0x16, 0x7a, 0xbb, 0x8c, 0x5e],
  ...[0x07, 0x9e, 0x09, 0xe2, 0xc8, 0xa8, 0x33, 0x9c],
];
