/// The first message of each side.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.2)
library;

import 'dart:math';
import 'dart:typed_data';

import 'cipher_suite.dart';
import 'compact.dart';
import 'der.dart';
import 'failure.dart';
import 'key_exchange.dart';
import 'message.dart';
import 'signature.dart';

/// The numbers of extensions.
abstract final class Extension() {
  static const serverName = 0;
  static const supportedGroups = 10;
  static const pointFormats = 11;
  static const signatureAlgorithms = 13;
  static const protocols = 16;

  /// "extended_master_secret". [RFC 7627](https://www.rfc-editor.org/rfc/rfc7627)
  static const mainSecret = 23;
  static const supportedVersions = 43;
  static const cookie = 44;
  static const authorities = 47;
  static const keyShare = 51;

  /// [RFC 5746](https://www.rfc-editor.org/rfc/rfc5746)
  static const renegotiation = 0xff01;
}

const version12 = 0x0303, version13 = 0x0304;

/// An extension with its number and its length.
List<int> extension(int type, List<int> content) => [
  ...field(2, type),
  ...sized(2, content),
];

/// Checks that the extension [bytes] of the other side, if there is one, has
/// the only format of points that is left.
/// [RFC 8422](https://www.rfc-editor.org/rfc/rfc8422#section-5.1.2)
void checkPointFormats(Uint8List? bytes) {
  if (bytes == null) return;
  final fields = FieldReader(bytes), formats = fields.list(1);
  fields.close();
  if (formats.contains(0)) return;
  throw const TlsFailure(
    .illegalParameter,
    'The other side does not take points as they are.',
  );
}

/// What a client asks for.
final class ClientHello(
  Random random, {

  /// The name of the server in DNS, if it has one.
  final String? domain,

  /// The names of what the client may speak in the connection, the best first.
  final List<Uint8List> protocols = const [],

  /// Whether a server may choose TLS 1.2.
  final bool allowsTls12 = true,
}) {
  final Uint8List random = randomBytes(random, 32);

  /// Nothing uses it any more, but devices between both sides expect it.
  /// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#appendix-E.4)
  final _session = randomBytes(random, 32);

  /// What the server may answer to, by the numbers of extensions. It may ask
  /// for a cookie without an offer.
  late final _offered = [
    Extension.cookie,
    if (domain != null) Extension.serverName,
    Extension.supportedGroups,
    Extension.signatureAlgorithms,
    if (protocols.isNotEmpty) Extension.protocols,
    Extension.supportedVersions,
    Extension.keyShare,
    if (allowsTls12) ...[
      Extension.pointFormats,
      Extension.mainSecret,
      Extension.renegotiation,
    ],
  ];

  /// The message with the keys of [shares], and with the [cookie] of a server that
  /// asked for it.
  Uint8List encode(List<KeyShare> shares, {Uint8List? cookie}) {
    final suites = CipherSuite.liked.where(
      (suite) => allowsTls12 || suite.signer == null,
    );
    return message(MessageType.clientHello, [
      ...field(2, version12),
      ...random,
      ...sized(1, _session),
      ...sized(2, _numbers([for (final suite in suites) suite.code])),
      // No compression, the only one there is.
      ...sized(1, [0]),
      ...sized(2, _extensions(shares, cookie)),
    ]);
  }

  List<int> _extensions(List<KeyShare> shares, Uint8List? cookie) {
    final all = <int>[];
    void add(int type, List<int> content) =>
        all.addAll(extension(type, content));

    if (domain case final domain?) {
      add(Extension.serverName, sized(2, [0, ...sized(2, domain.codeUnits)]));
    }
    final groups = _numbers([for (final group in Group.known) group.code]);
    add(Extension.supportedGroups, sized(2, groups));
    add(Extension.signatureAlgorithms, sized(2, _numbers(signatureKinds)));
    if (protocols.isNotEmpty) {
      final names = [for (final name in protocols) ...sized(1, name)];
      add(Extension.protocols, sized(2, names));
    }
    final versions = [version13, if (allowsTls12) version12];
    add(Extension.supportedVersions, sized(1, _numbers(versions)));
    if (allowsTls12) {
      // Points as they are, which is the only format left.
      add(Extension.pointFormats, sized(1, [0]));
      add(Extension.mainSecret, const []);
      add(Extension.renegotiation, sized(1, const []));
    }
    if (cookie != null) add(Extension.cookie, sized(2, cookie));
    final keys = <int>[];
    for (final share in shares) {
      keys
        ..addAll(field(2, share.group.code))
        ..addAll(sized(2, share.public));
    }
    add(Extension.keyShare, sized(2, keys));
    return all;
  }

  static List<int> _numbers(List<int> numbers) => [
    for (final number in numbers) ...field(2, number),
  ];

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
    List<int> allowed, {
    bool ignoresOthers = false,
  }) {
    extensions.forEach((type, _) {
      if (!_offered.contains(type)) {
        if (ignoresOthers) return;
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
    });
  }
}

/// What the server chose.
final class ServerHello._(
  /// Whether it chose TLS 1.2.
  final bool isOld,
  final CipherSuite suite,

  /// What the server said at random.
  final Uint8List random,
  final Map<int, Uint8List> extensions,
) {
  /// Whether it wants another [ClientHello] before it chooses a key.
  bool get asksAgain => isSame(random, askAgain);

  /// Reads the answer [message] to [client].
  factory of(Uint8List message, ClientHello client) {
    final fields = FieldReader.of(message), version = fields.number(2);
    final random = fields.take(32), session = fields.list(1);
    if (session.length > 32) throw malformedMessage;
    final code = fields.number(2), compression = fields.number(1);
    final extensions = fields.isEmpty
        ? <int, Uint8List>{}
        : fields.extensions();
    fields.close();
    final isOld = _isOld(version, extensions[Extension.supportedVersions]);
    if (isOld && !client.allowsTls12) {
      throw const TlsFailure(
        .protocolVersion,
        'The server does not speak TLS 1.3.',
      );
    }
    final suite = (isCompact ? CipherSuite.liked : CipherSuite.values)
        .where((suite) => suite.code == code && (suite.signer != null) == isOld)
        .firstOrNull;
    // A server of TLS 1.2 that knows the session wants to resume it, but there
    // is none.
    if (suite == null ||
        compression != 0 ||
        isSame(session, client._session) == isOld) {
      throw const TlsFailure(
        .illegalParameter,
        'The server chose what nobody asked for.',
      );
    }
    final answer = ServerHello._(
      isOld,
      suite,
      Uint8List.fromList(random),
      extensions,
    );
    if (isOld) {
      answer._checkAge();
    } else {
      client.check(extensions, [
        Extension.supportedVersions,
        Extension.keyShare,
        if (answer.asksAgain) Extension.cookie,
      ]);
    }
    return answer;
  }

  /// Whether [version] is TLS 1.2, unless the extension [chosen] has a newer
  /// one.
  static bool _isOld(int version, Uint8List? chosen) {
    if (version != version12) {
      throw const TlsFailure(
        .protocolVersion,
        'The server chose a version of TLS that nobody asked for.',
      );
    }
    if (chosen == null) return true;
    final reader = FieldReader(chosen), newer = reader.number(2);
    reader.close();
    if (newer == version13) return false;
    throw const TlsFailure(
      .illegalParameter,
      'The server chose a version of TLS that nobody asked for.',
    );
  }

  /// Checks that nobody made a server of TLS 1.3 choose TLS 1.2.
  void _checkAge() {
    final end = Uint8List.sublistView(random, 24);
    if (asksAgain) {
      throw const TlsFailure(
        .missingExtension,
        'The server asks again without a version.',
      );
    }
    if (isSame(end, downgrade12) || isSame(end, _downgrade11)) {
      throw const TlsFailure(
        .illegalParameter,
        'Somebody wants an older version of TLS than the server.',
      );
    }
  }

  /// The number of the group of the server, or of the one that it wants, and
  /// its part of the exchange.
  (int, Uint8List)? get share {
    final bytes = extensions[Extension.keyShare];
    if (bytes == null) return null;
    final fields = FieldReader(bytes), code = fields.number(2);
    final public = asksAgain ? Uint8List(0) : fields.list(2);
    fields.close();
    return (code, public);
  }

  /// What the server wants to have back.
  Uint8List? get cookie {
    final bytes = extensions[Extension.cookie];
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

/// The end of what a server of TLS 1.3 says at random when it chooses TLS 1.2,
/// or an older version.
const downgrade12 = [0x44, 0x4f, 0x57, 0x4e, 0x47, 0x52, 0x44, 1];
const _downgrade11 = [0x44, 0x4f, 0x57, 0x4e, 0x47, 0x52, 0x44, 0];
