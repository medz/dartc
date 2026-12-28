/// Connections of TLS that do not touch the network themselves.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'channel.dart';
import 'cipher_suite.dart';
import 'compact.dart';
import 'der.dart';
import 'failure.dart';
import 'handshake.dart';
import 'handshake12.dart';
import 'handshake13.dart';
import 'hello.dart';
import 'identity.dart';
import 'key_exchange.dart';
import 'message.dart';
import 'names.dart';
import 'offer.dart';
import 'public_key.dart';
import 'record.dart';
import 'roots.dart';
import 'signature.dart';
import 'transcript.dart';
import 'trust.dart';

part 'client.dart';
part 'server.dart';

/// One side of a connection of TLS, which does not touch the network itself.
///
/// Whoever uses it gives what arrives to [add], calls [read] until that is null,
/// and sends what [takeOutput] gives, also at the start and after a failure.
/// Each method that takes something from the other side may throw
/// a [TlsFailure]. After one, the connection is over.
sealed class TlsConnection(
  final Channel _channel,
  final Random _random,
  final void Function(String line)? _keyLog,
  final int? _recordsPerKey,
  final TlsIdentity? _identity,
) {
  Handshake? _handshake;
  var _hasEnded = false;

  /// Whether the network has nothing more.
  var _isCut = false;
  TlsFailure? _failure;

  /// What the client said at random, by which the log of keys names
  /// a connection.
  Uint8List get _clientRandom;

  /// Whether the other side may speak TLS 1.2.
  bool get _allowsTls12;

  /// Takes a [message] before both sides have chosen a version.
  void _begin(Uint8List message);

  TlsState get state =>
      _failure != null ? .failed : _handshake?.state ?? .shaking;

  /// Whether the other side said that nothing more follows.
  bool get hasEnded => _hasEnded;

  /// Whether nothing more can be sent.
  bool get isClosed => _channel.isClosed || _failure != null;

  /// The certificates of the other side, its own first, once the state is
  /// [TlsState.judging].
  List<Uint8List> get certificates => _handshake?.certificates ?? const [];

  /// Which of the protocols of both sides the server chose, if any.
  String? get protocol => switch (_handshake?.protocol) {
    null => null,
    final name => utf8.decode(name),
  };

  /// Takes the next [bytes] of the network, which must not change any more.
  /// Nothing counts that comes after the end of the other side or a failure.
  void add(Uint8List bytes) {
    if (!_hasEnded && _failure == null) _channel.add(bytes);
  }

  /// How many bytes to read from the network next, at most [most], which is
  /// positive. If the records to come are as long as the last one, those bytes
  /// end with a record, and nothing has to be copied to join its parts. Any
  /// other number is right too.
  int wholeRecords(int most) => _channel.wholeRecords(most);

  /// What to send now, or null if there is nothing.
  Uint8List? takeOutput() => _channel.takeOutput();

  /// Goes on with what arrived. Gives the next part of what the other side
  /// says, or null if there is none before more arrives or somebody judges.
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
  /// the other side gets to know.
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
    _handshake?.clear();
    _channel.clear();
  }

  void _take(Uint8List message) => switch (_handshake) {
    null => _begin(message),
    final handshake => handshake.take(message),
  };

  void _log(String label, Uint8List secret) {
    String digits(Uint8List bytes) =>
        [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
            .join();
    _keyLog?.call('$label ${digits(_clientRandom)} ${digits(secret)}');
  }

  /// Takes an alert of the other side.
  void _hear(Uint8List content) {
    if (content.length != 2) throw malformedMessage;
    final level = content[0], code = content[1];
    final isOld = _isOld ?? _allowsTls12;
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
      'The other side ended the connection: ${alert?.name ?? 'alert $code'}.',
    );
    _fail(failure, tells: false);
    throw failure;
  }

  static const _strangeAlert = TlsFailure(
    .illegalParameter,
    'The other side sent an alert of a level that there is not.',
  );

  /// Takes the end of what the other side says. In TLS 1.2 it is that of both sides.
  void _end() {
    _hasEnded = true;
    if (_isOld!) close();
    if (_channel.isClosed) _clear();
  }

  /// Whether both sides speak TLS 1.2, if that is known.
  bool? get _isOld => switch (_handshake) {
    null => null,
    final handshake => handshake is Handshake12,
  };

  /// Why the other side is not to be trusted at the time [now], or null if it
  /// is, because one of [roots] vouches for its certificate. That of a server
  /// has to be for the host that the client wants. Who a client is does not
  /// matter to this.
  TlsFailure? judge(TlsRoots roots, {required DateTime now}) =>
      judgeAt(roots, now.microsecondsSinceEpoch);

  /// As [judge], where [now] is in microseconds since 1970. A program without
  /// any [DateTime] needs no rules of time zones, which take room.
  TlsFailure? judgeAt(TlsRoots roots, int now) {
    final handshake = _handshake;
    if (handshake == null || state != .judging) {
      throw StateError('There is nothing to judge.');
    }
    return _judge(handshake, roots, now);
  }

  TlsFailure? _judge(Handshake handshake, TlsRoots roots, int now);

  /// Goes on with the connection, since this is the side that was meant.
  void accept() {
    if (state != .judging) throw StateError('There is nothing to judge.');
    _guard(_handshake!.accept);
  }

  /// Ends the connection, since [failure] shows that this is not the side that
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

  /// Tells the other side that nothing more follows. What it still sends can be
  /// read. Before the connection is open, this gives it up. In TLS 1.2, the end
  /// of the other side closes this one too.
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
    const TlsFailure(.userCanceled, 'This side gave up.'),
    tells: false,
  );

  /// Takes the end of what the network brings. If the other side did not say that
  /// it is the end, somebody may have cut the connection, so [read] throws once it
  /// has given everything before. The alert of the failure is
  /// [Alert.closeNotify] if the last record is whole. Many servers end
  /// like that, so whoever knows by other means that nothing is missing may go on.
  void finish() => _isCut = true;

  Never _miss() {
    final failure = _channel.isWhole
        ? const TlsFailure(
            .closeNotify,
            'The connection ended before the other side said so.',
          )
        : const TlsFailure(
            .decodeError,
            'The connection ended in the middle of a message.',
          );
    _fail(failure, tells: false);
    throw failure;
  }
}

/// How many records AES-GCM may protect with one key: 2^24.5. In TLS 1.3 a new
/// key comes earlier.
const _mostOldRecords = 23726566;

/// The bytes of the names of [protocols].
List<Uint8List> _namesOf(List<String> protocols) {
  final names = [for (final name in protocols) _protocol(name)];
  // A message of 2^16 bytes has to hold them.
  if (names.fold(0, (sum, name) => sum + 1 + name.length) > 1 << 15) {
    throw ArgumentError.value(protocols, 'protocols', 'too many');
  }
  return names;
}

Uint8List _protocol(String name) {
  final bytes = utf8.encode(name);
  if (bytes.isEmpty || bytes.length > 255) {
    throw ArgumentError.value(name, 'protocols', 'not of 1 to 255 bytes');
  }
  return bytes;
}
