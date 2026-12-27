part of 'tls.dart';

/// One side of a connection.
final class TlsSession._(
  final TlsIdentity _identity,
  final TlsRequest _request,

  /// Called when the system has told whether it trusts the other side.
  final void Function() _onProgress,
) {
  /// Throws a [TlsFailure] if [identity] is damaged, or if a server has none.
  static TlsSession open(
    TlsIdentity identity,
    TlsRequest request, {
    required void Function() onProgress,
  }) => _run(() {
    if (request.host == null && identity._self == null) {
      throw const TlsFailure('A server needs a certificate and its key');
    }
    return ._(identity, request, onProgress).._side;
  });

  late final own.TlsConnection _side = switch (_request.host) {
    final host? => own.TlsClient(
      host: host,
      protocols: _request.protocols,
      identity: _identity._self,
      allowsTls12: !_identity.needsTls13,
      keyLog: _keyLog,
    ),
    null => own.TlsServer(
      identity: _identity._self!,
      protocols: _request.protocols,
      needsProtocol: false,
      asksClient: _request.requestsCertificate,
      needsClient: _request.requiresCertificate,
      authorities: _identity._authorities,
      allowsTls12: !_identity.needsTls13,
      keyLog: _keyLog,
    ),
  };

  void Function(String line)? get _keyLog => switch (_request.keyLog) {
    null => null,
    final log => (line) => log('$line\n'),
  };

  /// What came together with the end of the handshake.
  Uint8List? _early;

  /// Whether the system has not yet told if it trusts the other side, and what
  /// it told.
  var _isAsking = false;
  (own.TlsFailure?,)? _verdict;

  var _isClosed = false;

  /// How many bytes to read next, at most [most], so that they likely end with
  /// a record.
  int wholeRecords(int most) => _side.wholeRecords(most);

  /// Takes what the other side sent. Nobody else may change [data] any more.
  void receive(Uint8List data) => _side.add(data);

  /// The other side sends no more.
  void receiveEnd() => _side.finish();

  /// What to send to the other side, or null.
  Uint8List? takeOutput() => _side.takeOutput();

  /// Goes on until the connection is there, or needs more from the other side.
  /// Gives whether it is there.
  bool shakeHands() => _run(() {
    while (_side.state != .open) {
      if (_side.state == .judging) {
        if (!_judge()) return false;
      } else {
        _early = _side.read();
        if (_side.state == .shaking) return false;
      }
    }
    return true;
  });

  /// Decides about the other side, or tells that the system still has to.
  bool _judge() {
    if (_isAsking) return false;
    if (_verdict case (final failure,)?) {
      _decide(failure);
      return true;
    }
    certificate = _side.certificates.first;
    final now = wallMicroseconds();
    final answer = _identity.withSystemRoots
        ? own.judgeAsSystemAt(_side, now, others: _identity._roots)
        : _side.judgeAt(_identity._roots, now);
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
    if (!_isClosed) _onProgress();
  }

  void _decide(own.TlsFailure? failure) {
    if (failure == null || _request._accepts(certificate!)) {
      return _side.accept();
    }
    _side.reject(failure);
    throw TlsFailure(
      'The certificate is not trusted: ${failure.message}',
      isDistrust: true,
    );
  }

  /// Gives the other side's data, an empty list if it needs more for that, or
  /// null at its end.
  Uint8List? read() => _run(() {
    try {
      final text = _early ?? _side.read();
      _early = null;
      return text ?? (_side.hasEnded ? null : Uint8List(0));
    } on own.TlsFailure catch (failure) {
      // Programs that use `dart:io` of the official dart never say that they
      // end, and others do not either.
      if (failure.alert != .closeNotify) rethrow;
      wasCut = true;
      return null;
    }
  });

  /// Whether the other side ended without saying so. Then somebody else may have
  /// cut the connection.
  var wasCut = false;

  /// Encrypts all bytes.
  void write(Uint8List data) => _run(() {
    // The end of the other side closes both in TLS 1.2.
    if (_side.isClosed) throw const TlsFailure('The connection has ended');
    for (var at = 0; at < data.length;) {
      at += _side.write(Uint8List.sublistView(data, at));
    }
  });

  /// Tells the other side that nothing more comes, where that still lets this
  /// side read.
  void end() => _side.close();

  /// Gives the memory back.
  void close() {
    _isClosed = true;
    _side.abandon();
  }

  /// The certificate of the other side.
  Uint8List? certificate;

  /// The protocol that both sides chose.
  String? get protocol => _side.protocol;
}
