/// The side of a connection that asks.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'certificate.dart';
import 'channel.dart';
import 'failure.dart';
import 'handshake.dart';
import 'handshake12.dart';
import 'handshake13.dart';
import 'hello.dart';
import 'identity.dart';
import 'key_exchange.dart';
import 'message.dart';
import 'names.dart';
import 'record.dart';
import 'roots.dart';
import 'transcript.dart';
import 'trust.dart';

/// A client of TLS that does not touch the network itself.
///
/// Whoever uses it gives what arrives to [add], calls [read] until that is null,
/// and sends what [takeOutput] gives, also at the start and after a failure.
/// Each method that takes something from the server may throw a [TlsFailure].
/// After one, the connection is over.
final class TlsClient._(
  /// The name or the address that the certificate of the server must have.
  final String host,
  final ClientHello _hello,
  final Random _random,
  final void Function(String line)? _keyLog,
  final int? _recordsPerKey,
  final TlsIdentity? _identity,
) {
  final _channel = Channel();
  late final _said = Transcript(keepsAll: _identity != null);
  late var _share = KeyShare(Group.values.first, _random);

  /// What the server said when it asked for another first message.
  ServerHello? _wish;
  Handshake? _handshake;
  var _hasEnded = false;

  /// Whether the network has nothing more.
  var _isCut = false;
  TlsFailure? _failure;

  /// Starts a connection to [host], over which the client may speak one of
  /// [protocols], the best first.
  ///
  /// A server that asks gets to know [identity], once somebody has accepted that
  /// server. It gets no certificate if there is none, or if it knows no
  /// signature that fits the key, and may end the connection then.
  ///
  /// [keyLog] gets lines by which others can read the whole connection, in the
  /// format of [RFC 9850](https://www.rfc-editor.org/rfc/rfc9850). It is for
  /// finding errors. Unless it [allowsTls12], the server has to speak TLS 1.3.
  ///
  /// After [recordsPerKey] records this side takes a new key. TLS 1.2 has none,
  /// so that the connection ends there, unless its cipher is ChaCha20. The
  /// default is what [AES-GCM][limit] is good for.
  ///
  /// [limit]: https://www.rfc-editor.org/rfc/rfc9846#section-5.5
  factory({
    required String host,
    List<String> protocols = const [],
    TlsIdentity? identity,
    Random? random,
    void Function(String line)? keyLog,
    bool allowsTls12 = true,
    int? recordsPerKey,
  }) {
    final names = [for (final name in protocols) _protocol(name)];
    // A message of 2^16 bytes has to hold them.
    if (names.fold(0, (sum, name) => sum + 1 + name.length) > 1 << 15) {
      throw ArgumentError.value(protocols, 'protocols', 'too many');
    }
    final source = random ?? Random.secure();
    final hello = ClientHello(
      source,
      domain: domainOf(host),
      protocols: names,
      allowsTls12: allowsTls12,
    );
    return TlsClient._(host, hello, source, keyLog, recordsPerKey, identity)
      .._greet();
  }

  static Uint8List _protocol(String name) {
    final bytes = utf8.encode(name);
    if (bytes.isEmpty || bytes.length > 255) {
      throw ArgumentError.value(name, 'protocols', 'not of 1 to 255 bytes');
    }
    return bytes;
  }

  void _greet({Uint8List? cookie}) {
    final message = _hello.encode(_share, cookie: cookie);
    _said.add(message);
    _channel.sendMessage(message);
  }

  TlsState get state =>
      _failure != null ? .failed : _handshake?.state ?? .shaking;

  /// Whether the server said that nothing more follows.
  bool get hasEnded => _hasEnded;

  /// Whether nothing more can be sent.
  bool get isClosed => _channel.isClosed || _failure != null;

  /// The certificates of the server, its own first, once the state is
  /// [TlsState.judging].
  List<Uint8List> get certificates => _handshake?.certificates ?? const [];

  /// Which of the protocols of the client the server chose, if any.
  String? get protocol => switch (_handshake?.protocol) {
    null => null,
    final name => utf8.decode(name),
  };

  /// Takes the next [bytes] of the network, which must not change any more.
  /// Nothing counts that comes after the end of the server or a failure.
  void add(Uint8List bytes) {
    if (!_hasEnded && _failure == null) _channel.add(bytes);
  }

  /// What to send now, or null if there is nothing.
  Uint8List? takeOutput() => _channel.takeOutput();

  /// Goes on with what arrived. Gives the next part of the text of the server,
  /// or null if there is none before more arrives or somebody judges.
  Uint8List? read() => _guard(() {
    while (state != .judging && !_hasEnded) {
      final next = _channel.next();
      if (next == null) return _isCut ? _miss() : null;
      final (type, content) = next;
      switch (type) {
        case ContentType.handshake:
          _take(content);
        case ContentType.alert:
          _hear(content);
        case ContentType.applicationData when state == .open:
          if (content.isNotEmpty) return content;
        case ContentType.changeCipherSpec when _handshake != null:
          _handshake!.takeChange(content);
        default:
          throw unexpected;
      }
    }
    return null;
  });

  /// Does [action], unless something went wrong before. If it goes wrong now,
  /// the server gets to know.
  T _guard<T>(T Function() action) {
    if (_failure case final failure?) throw failure;
    try {
      return action();
    } on TlsFailure catch (failure) {
      _fail(failure, tells: true);
      rethrow;
    }
  }

  void _fail(TlsFailure failure, {required bool tells}) {
    if (_failure != null) return;
    if (tells) _channel.sendAlert(failure.alert);
    _failure = failure;
    _clear();
  }

  void _clear() {
    _share.clear();
    _handshake?.clear();
    _channel.clear();
  }

  void _take(Uint8List message) {
    if (_handshake case final handshake?) {
      handshake.take(message);
      return;
    }
    if (message[0] == MessageType.helloRequest && _hello.allowsTls12) {
      // This is the handshake that it wants.
      FieldReader.of(message).close();
      return _channel.countIdle();
    }
    if (message[0] != MessageType.serverHello) throw unexpected;
    final answer = ServerHello.of(message, _hello);
    _said
      ..choose(answer.suite.hash, asksAgain: answer.asksAgain)
      ..add(message);
    if (answer.asksAgain) {
      _askAgain(answer);
    } else if (answer.isOld) {
      _startOld(answer);
    } else {
      _start(answer);
    }
  }

  /// Sends another first message, as [wish] of the server says.
  void _askAgain(ServerHello wish) {
    if (_wish != null) throw unexpected;
    _wish = wish;
    _channel
      ..checkBoundary()
      ..owesChange = true;
    final cookie = wish.cookie;
    if (wish.share case (final code, _)?) {
      final group = Group.values
          .where((group) => group.code == code && group != _share.group)
          .firstOrNull;
      if (group == null) throw _wrongShare;
      _share.clear();
      _share = KeyShare(group, _random);
    } else if (cookie == null) {
      throw const TlsFailure(
        .illegalParameter,
        'The server asks for the same once more.',
      );
    }
    _greet(cookie: cookie);
  }

  void _startOld(ServerHello answer) {
    if (_wish != null) {
      throw const TlsFailure(
        .illegalParameter,
        'The server changed its mind about the version.',
      );
    }
    _handshake = Handshake12(
      _channel,
      _said,
      _hello,
      answer.suite,
      answer,
      offered: _share,
      random: _random,
      log: _log,
      identity: _identity,
      // 2^24.5, as in TLS 1.3, where a new key comes earlier.
      recordsPerKey: _recordsPerKey ?? 23726566,
    );
  }

  void _start(ServerHello answer) {
    final wish = _wish, share = answer.share;
    if (share == null) {
      throw const TlsFailure(
        .missingExtension,
        'The server has no part in the exchange of keys.',
      );
    }
    if (wish != null && wish.suite != answer.suite) {
      throw const TlsFailure(
        .illegalParameter,
        'The server changed its mind about the cipher.',
      );
    }
    final (code, public) = share;
    final secret = code == _share.group.code ? _share.secret(public) : null;
    if (secret == null) throw _wrongShare;
    _share.clear();
    if (wish == null) _channel.owesChange = true;
    _handshake = Handshake13(
      _channel,
      _said,
      _hello,
      answer.suite,
      secret,
      log: _log,
      identity: _identity,
      random: _random,
      recordsPerKey: _recordsPerKey ?? 1 << 23,
    );
  }

  static const _wrongShare = TlsFailure(
    .illegalParameter,
    'The server has a wrong part in the exchange of keys.',
  );

  void _log(String label, Uint8List secret) {
    String digits(Uint8List bytes) =>
        [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
            .join();
    _keyLog?.call('$label ${digits(_hello.random)} ${digits(secret)}');
  }

  /// Takes an alert of the server.
  void _hear(Uint8List content) {
    if (content.length != 2) throw malformedMessage;
    final level = content[0], code = content[1];
    final isOld = _isOld ?? _hello.allowsTls12;
    if (isOld && level != 1 && level != 2) throw _strangeAlert;
    if (code == Alert.closeNotify.code) {
      if (state == .open) return _end();
      _channel.sendAlert(.closeNotify);
    } else if (code == Alert.userCanceled.code || isOld && level == 1) {
      return _channel.countIdle();
    }
    final alert = Alert.values.where((alert) => alert.code == code).firstOrNull;
    final failure = TlsFailure(
      alert ?? .generalError,
      'The server ended the connection: ${alert?.name ?? 'alert $code'}.',
    );
    _fail(failure, tells: false);
    throw failure;
  }

  static const _strangeAlert = TlsFailure(
    .illegalParameter,
    'The server sent an alert of a level that there is not.',
  );

  /// Takes the end of what the server says. In TLS 1.2 it is that of both sides.
  void _end() {
    _hasEnded = true;
    if (_isOld!) close();
    if (_channel.isClosed) _clear();
  }

  /// Whether the server speaks TLS 1.2, if that is known.
  bool? get _isOld => switch (_handshake) {
    null => null,
    final handshake => handshake is Handshake12,
  };

  /// Why the server is not to be trusted at the time [now], or null if it is,
  /// because one of [roots] vouches for its certificate.
  TlsFailure? judge(TlsRoots roots, {required DateTime now}) {
    final handshake = _handshake;
    if (handshake == null || state != .judging) {
      throw StateError('There is nothing to judge.');
    }
    final others = <Certificate>[];
    for (final bytes in handshake.certificates.skip(1)) {
      try {
        others.add(Certificate(bytes));
      } on TlsFailure {
        // Another path may do without it.
      }
    }
    return judgeServer(
      handshake.leaf,
      others,
      roots.certificates,
      host: host,
      now: now,
    );
  }

  /// Goes on with the connection, since this is the server that was meant.
  void accept() {
    if (state != .judging) throw StateError('There is nothing to judge.');
    _guard(_handshake!.accept);
  }

  /// Ends the connection, since [failure] shows that this is not the server that
  /// was meant.
  void reject(TlsFailure failure) {
    if (state != .judging) throw StateError('There is nothing to judge.');
    _fail(failure, tells: true);
  }

  /// Protects the start of [text], as much as one record holds, and tells how
  /// many bytes that are.
  int write(Uint8List text) {
    if (_failure case final failure?) throw failure;
    if (state != .open || _channel.isClosed) {
      throw StateError('The connection is not open.');
    }
    if (text.isEmpty) return 0;
    _guard(_handshake!.prepareText);
    final count = text.length < longestText ? text.length : longestText;
    _channel.sendText(Uint8List.sublistView(text, 0, count));
    return count;
  }

  /// Tells the server that nothing more follows. What it still sends can be
  /// read. Before the connection is open, this gives it up. In TLS 1.2, the end
  /// of the server closes this side too.
  void close() {
    if (_channel.isClosed || state == .failed) return;
    final isOpen = state == .open;
    if (!isOpen) _channel.sendAlert(.userCanceled);
    _channel.sendAlert(.closeNotify);
    if (isOpen) {
      if (_hasEnded) _clear();
      return;
    }
    abandon();
  }

  /// Gives the connection up without a word, since nobody can send it any more.
  void abandon() => _fail(
    const TlsFailure(.userCanceled, 'The client gave up.'),
    tells: false,
  );

  /// Takes the end of what the network brings. If the server did not say that it
  /// is the end, somebody may have cut the connection, so [read] throws once it
  /// has given everything before. The alert of the failure is
  /// [Alert.closeNotify] if the last record is whole. Many servers end like
  /// that, so whoever knows by other means that nothing is missing may go on.
  void finish() => _isCut = true;

  Never _miss() {
    final failure = _channel.isWhole
        ? const TlsFailure(
            .closeNotify,
            'The connection ended before the server said so.',
          )
        : const TlsFailure(
            .decodeError,
            'The connection ended in the middle of a message.',
          );
    _fail(failure, tells: false);
    throw failure;
  }
}
