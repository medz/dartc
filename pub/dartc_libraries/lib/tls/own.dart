part of 'tls.dart';

/// `package:tls`, which asks nothing of the system but whom it trusts.
final class _Own() extends TlsLibrary {
  @override
  TlsAbilities? abilities({required bool isServer}) => isServer
      ? null
      : const TlsAbilities('dartc', newest: .tls13, logged: {.tls12, .tls13});

  @override
  Object _prepare(TlsIdentity identity) =>
      _OwnSession.run(() => _OwnIdentity(identity));

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _OwnSession(identity, native as _OwnIdentity, request);
}

/// What all connections of an identity share.
final class _OwnIdentity(TlsIdentity identity) {
  final roots = own.TlsRoots.der(identity.trusted);
  final own.TlsIdentity? _self = identity.chain.isEmpty
      ? null
      : identity.key?._identify(identity.chain);
}

final class _OwnSession(
  final TlsIdentity _identity,
  final _OwnIdentity _shared,
  final TlsRequest _request,
) extends TlsSession {
  late final _client = own.TlsClient(
    host: _request.host!,
    protocols: _request.protocols,
    identity: _shared._self,
    allowsTls12: !_identity.needsTls13,
    keyLog: switch (_request.keyLog) {
      null => null,
      final log => (line) => log('$line\n'),
    },
  );

  /// What came together with the end of the handshake.
  Uint8List? _early;

  /// Whether the system has not yet told if it trusts the server, and what it
  /// told.
  var _isAsking = false;
  (own.TlsFailure?,)? _verdict;

  var _isClosed = false;

  static T run<T>(T Function() action) {
    try {
      return action();
    } on own.TlsFailure catch (failure) {
      throw TlsFailure(failure.message);
    }
  }

  @override
  void receive(Uint8List data) => _client.add(data);

  @override
  void receiveEnd() => _client.finish();

  @override
  Uint8List? takeOutput() => _client.takeOutput();

  @override
  bool shakeHands() => run(() {
    while (_client.state != .open) {
      if (_client.state == .judging) {
        if (!_judge()) return false;
      } else {
        _early = _client.read();
        if (_client.state == .shaking) return false;
      }
    }
    return true;
  });

  /// Decides about the server, or tells that the system still has to.
  bool _judge() {
    if (_isAsking) return false;
    if (_verdict case (final failure,)?) {
      _decide(failure);
      return true;
    }
    certificate = _client.certificates.first;
    final now = DateTime.now();
    final answer = _identity.withSystemRoots
        ? own.judgeAsSystem(_client, now: now, others: _shared.roots)
        : _client.judge(_shared.roots, now: now);
    if (answer is! Future<own.TlsFailure?>) {
      _decide(answer);
      return true;
    }
    _isAsking = true;
    answer.then(_hear, onError: (Object error) => _hear(_silence));
    return false;
  }

  static const _silence = own.TlsFailure(
    .internalError,
    'The system does not tell whom it trusts.',
  );

  void _hear(own.TlsFailure? failure) {
    _isAsking = false;
    _verdict = (failure,);
    if (!_isClosed) onProgress?.call();
  }

  void _decide(own.TlsFailure? failure) {
    if (failure == null || _request._accepts(certificate!)) {
      return _client.accept();
    }
    _client.reject(failure);
    throw TlsFailure(
      'The certificate is not trusted: ${failure.message}',
      isDistrust: true,
    );
  }

  @override
  Uint8List? read(int most) => run(() {
    try {
      final text = _early ?? _client.read();
      _early = null;
      return text ?? (_client.hasEnded ? null : Uint8List(0));
    } on own.TlsFailure catch (failure) {
      // Servers that use `dart:io` of the official dart never say that they
      // end, and others do not either.
      if (failure.alert != .closeNotify) rethrow;
      wasCut = true;
      return null;
    }
  });

  @override
  var wasCut = false;

  @override
  void write(Uint8List data) => run(() {
    // The end of the server closes both sides in TLS 1.2.
    if (_client.isClosed) throw const TlsFailure('The connection has ended');
    for (var at = 0; at < data.length;) {
      at += _client.write(Uint8List.sublistView(data, at));
    }
  });

  @override
  void end() => _client.close();

  @override
  void close() {
    _isClosed = true;
    _client.abandon();
  }

  @override
  Uint8List? certificate;

  @override
  String? get protocol => _client.protocol;
}
