/// The first message of a client as a server gets it, and the answers.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.2)
library;

import 'dart:typed_data';

import 'cipher_suite.dart';
import 'failure.dart';
import 'hello.dart';
import 'key_exchange.dart';
import 'message.dart';
import 'public_key.dart';

/// What a client offers.
final class ClientOffer._(
  /// Whether both sides will speak TLS 1.2.
  final bool isOld,

  /// What the client said at random, and what an answer has to repeat.
  final Uint8List random,
  final Uint8List _session,

  /// The numbers of suites, among them those that only tell something.
  final Set<int> _suites,
  final Map<int, Uint8List> _extensions,
) {
  /// Reads [message] for a server that speaks TLS 1.2 only if it
  /// [allowsTls12].
  factory of(Uint8List message, {required bool allowsTls12}) {
    final fields = FieldReader.of(message), version = fields.number(2);
    final random = fields.take(32), session = fields.list(1);
    if (session.length > 32) throw malformedMessage;
    final suites = _numbers(fields.part(2));
    final compressions = fields.list(1);
    final extensions = fields.isEmpty
        ? <int, Uint8List>{}
        : fields.extensions();
    fields.close();
    final versions = switch (extensions[Extension.supportedVersions]) {
      null => [if (version >= version12) version12],
      final bytes => _whole(bytes, (fields) => _numbers(fields.part(1))),
    };
    final isOld = !versions.contains(version13);
    if (isOld && !(allowsTls12 && versions.contains(version12))) {
      throw const TlsFailure(
        .protocolVersion,
        'The client speaks no version of TLS that the server does.',
      );
    }
    if (isOld && suites.contains(_isFallback)) {
      throw const TlsFailure(
        .inappropriateFallback,
        'Somebody made the client take an older version of TLS.',
      );
    }
    if (!compressions.contains(0) || !isOld && compressions.length > 1) {
      throw const TlsFailure(
        .illegalParameter,
        'The client wants to compress what it says.',
      );
    }
    final keys = extensions.keys;
    if (!isOld && keys.contains(_formerKey)) {
      if (keys.last != _formerKey) throw _wrong;
      if (!keys.contains(_formerKeyModes)) throw _incomplete;
    }
    // The message belongs to the network, and these are needed later.
    return ClientOffer._(
      isOld,
      Uint8List.fromList(random),
      Uint8List.fromList(session),
      suites,
      extensions,
    );
  }

  /// All that [read] reads of [bytes].
  static T _whole<T>(Uint8List bytes, T Function(FieldReader fields) read) {
    final fields = FieldReader(bytes), result = read(fields);
    fields.close();
    return result;
  }

  /// The numbers of 16 bits in [list], which has at least one.
  static Set<int> _numbers(FieldReader list) {
    final numbers = <int>{};
    do {
      numbers.add(list.number(2));
    } while (!list.isEmpty);
    return numbers;
  }

  Set<int> _listOf(int extension) => switch (_extensions[extension]) {
    null => const {},
    final bytes => _whole(bytes, (fields) => _numbers(fields.part(2))),
  };

  /// The best suite that both sides know, or null. In TLS 1.2 the server signs
  /// as [signer].
  CipherSuite? suiteFor(Signer signer) {
    final known = {
      for (final suite in CipherSuite.liked)
        if (suite.signer == (isOld ? signer : null)) suite.code: suite,
    };
    // A client that likes ChaCha20 most has no instructions for AES, and is
    // mostly the slower side.
    final wish = _suites.map((code) => known[code]).nonNulls.firstOrNull;
    if (wish?.cipher == .chaCha20) return wish;
    return known.values
        .where((suite) => _suites.contains(suite.code))
        .firstOrNull;
  }

  /// Whether the client knows the curve of a [key], or that is of RSA. In
  /// TLS 1.3 the kinds of [signatures] tell that.
  /// [RFC 8422](https://www.rfc-editor.org/rfc/rfc8422#section-5.3)
  bool knowsCurveOf(PrivateKey key) =>
      !isOld ||
      key.curve == null ||
      groups.any((group) => group.curve == key.curve);

  /// The groups that both sides know, the best first.
  late final List<Group> groups = () {
    final known = _listOf(Extension.supportedGroups);
    if (known.isEmpty) {
      if (!isOld) throw _incomplete;
      // An old client that does not say has this one.
      return const [Group.p256];
    }
    return [
      for (final group in isOld ? Group.old : Group.values)
        if (known.contains(group.code)) group,
    ];
  }();

  /// The numbers of the kinds of signatures that the client knows.
  Uint8List get signatures =>
      switch (_extensions[Extension.signatureAlgorithms]) {
        final bytes? => _whole(bytes, (fields) => fields.list(2)),
        null when isOld => Uint8List(0),
        null => throw _incomplete,
      };

  /// What the client has for the exchange of keys, by the number of the group.
  late final Map<int, Uint8List> shares = () {
    final bytes = _extensions[Extension.keyShare];
    if (bytes == null) throw _incomplete;
    final shares = <int, Uint8List>{};
    final known = _listOf(Extension.supportedGroups);
    final list = _whole(bytes, (fields) => fields.part(2));
    while (!list.isEmpty) {
      final code = list.number(2), public = list.list(2);
      if (public.isEmpty) throw malformedMessage;
      if (shares.containsKey(code) || !known.contains(code)) throw _wrong;
      shares[code] = public;
    }
    return shares;
  }();

  /// The names of what the client may speak, the best first.
  /// [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301#section-3.1)
  List<Uint8List> get protocols {
    final bytes = _extensions[Extension.protocols];
    if (bytes == null) return const [];
    final list = _whole(bytes, (fields) => fields.part(2));
    final names = <Uint8List>[];
    do {
      final name = list.list(1);
      if (name.isEmpty) throw malformedMessage;
      names.add(Uint8List.fromList(name));
    } while (!list.isEmpty);
    return names;
  }

  /// Whether text may follow at once, protected by a key of a former
  /// connection.
  bool get hasEarlyText => _extensions.containsKey(_earlyText);

  /// Whether the keys of TLS 1.2 can depend on all that both sides say.
  bool get isBound => _extensions.containsKey(Extension.mainSecret);

  /// The answer that asks for another first message, with a key of [group].
  Uint8List askFor(CipherSuite suite, Group group) =>
      _answer(suite, askAgain, field(2, group.code));

  /// The answer that chooses TLS 1.3 with [suite] and the [share] of [group].
  Uint8List accept(
    CipherSuite suite,
    Uint8List random,
    Group group,
    Uint8List share,
  ) => _answer(suite, random, [...field(2, group.code), ...sized(2, share)]);

  Uint8List _answer(CipherSuite suite, List<int> random, List<int> share) =>
      message(MessageType.serverHello, [
        ...field(2, version12),
        ...random,
        ...sized(1, _session),
        ...field(2, suite.code),
        0,
        ...sized(2, [
          ...extension(Extension.supportedVersions, field(2, version13)),
          ...extension(Extension.keyShare, share),
        ]),
      ]);

  /// The answer that chooses TLS 1.2 with [suite] and maybe [protocol].
  Uint8List acceptOld(
    CipherSuite suite,
    Uint8List random,
    Uint8List? protocol,
  ) {
    // The one that says that this is no handshake after another.
    final renegotiation = _extensions[Extension.renegotiation];
    if (renegotiation != null &&
        _whole(renegotiation, (fields) => fields.list(1)).isNotEmpty) {
      throw const TlsFailure(
        .handshakeFailure,
        'Somebody wants to go on with another connection.',
      );
    }
    checkPointFormats(_extensions[Extension.pointFormats]);
    final extensions = [
      if (renegotiation != null || _suites.contains(_isFirst))
        ...extension(Extension.renegotiation, sized(1, const [])),
      if (isBound) ...extension(Extension.mainSecret, const []),
      if (_extensions.containsKey(Extension.pointFormats))
        ...extension(Extension.pointFormats, sized(1, [0])),
      if (protocol != null)
        ...extension(Extension.protocols, sized(2, sized(1, protocol))),
    ];
    return message(MessageType.serverHello, [
      ...field(2, version12),
      ...random,
      // There is no session that the client could resume.
      ...sized(1, const []),
      ...field(2, suite.code),
      0,
      // A client that sent none may not know what they are.
      if (extensions.isNotEmpty) ...sized(2, extensions),
    ]);
  }

  /// A suite that only says that this is the first handshake of a connection
  /// ([RFC 5746](https://www.rfc-editor.org/rfc/rfc5746#section-3.3)), and one
  /// that says that a newer version did not work
  /// ([RFC 7507](https://www.rfc-editor.org/rfc/rfc7507)).
  static const _isFirst = 0x00ff, _isFallback = 0x5600;

  /// Extensions for those who resume sessions.
  static const _formerKey = 41, _earlyText = 42, _formerKeyModes = 45;

  static const _incomplete = TlsFailure(
    .missingExtension,
    'The client leaves out what TLS 1.3 needs.',
  );
  static const _wrong = TlsFailure(
    .illegalParameter,
    'The client said something that makes no sense.',
  );
}
