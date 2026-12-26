part of '../dartc_driver.dart';

/// Each isolate has a heap of its own, so more of them take more memory.
const _mostIsolates = 8;

/// Whether others can help. The library of the compiler starts none, since the
/// threads of C share what a library has.
const _hasOthers = bool.fromEnvironment('dartc.isolates', defaultValue: true);

/// What an isolate does for this one. It gets a copy, so it holds only what it
/// needs.
abstract interface class _Server<Q, R>() {
  R answer(Q request);

  /// What it knows once it has answered everything.
  Object? get result;
}

/// Isolates that each have a server like the same one. They answer in any
/// order, but one gets its requests in the order in which they were sent.
final class _Isolates<Q, R>._(int count) {
  final _port = ReceivePort();
  late final _replies = StreamIterator<Object?>(_port);
  final _requests = List<SendPort?>.filled(count, null);

  /// How many answers each one owes.
  final _owed = List.filled(count, 0);
  late final Future<List<Object?>> _results;

  static Future<_Isolates<Q, R>> start<Q, R>(
    int count,
    _Server<Q, R> server,
  ) async {
    final isolates = _Isolates<Q, R>._(count);
    await isolates._start(server);
    return isolates;
  }

  Future<void> _start(_Server<Q, R> server) async {
    _results = Future.wait([
      for (var i = 0; i < _owed.length; i++) _serve(server, i, _port.sendPort),
    ], eagerError: true);
    // No more come from an isolate that failed.
    unawaited(_results.then((_) {}, onError: (_) => _port.close()));
    for (final _ in _owed) {
      final (number, requests) = await _next() as (int, SendPort);
      _requests[number] = requests;
    }
  }

  /// Whether each one has enough to do until an answer comes. What waits for
  /// longer than that only takes memory.
  bool get areBusy => _owed.reduce(min) >= _mostOwed;
  static const _mostOwed = 8;

  /// Sends [request] to the one that owes the fewest answers.
  void send(Q request) {
    var least = 0;
    for (var i = 1; i < _owed.length; i++) {
      if (_owed[i] < _owed[least]) least = i;
    }
    _owed[least]++;
    _requests[least]!.send(request);
  }

  /// The next answer to something that was sent.
  Future<R> next() async {
    final (number, answer) = await _next() as (int, R);
    _owed[number]--;
    return answer;
  }

  /// What the servers know at the end.
  Future<List<Object?>> stop() {
    for (final requests in _requests) {
      requests!.send(null);
    }
    _port.close();
    return _results;
  }

  Future<Object?> _next() async {
    // Without another one, this tells why.
    if (!await _replies.moveNext()) await _results;
    return _replies.current;
  }

  /// This has nothing around it that would go to the isolate too.
  static Future<Object?> _serve<Q, R>(
    _Server<Q, R> server,
    int number,
    SendPort replies,
  ) => Isolate.run(() async {
    final requests = ReceivePort();
    replies.send((number, requests.sendPort));
    await for (final request in requests) {
      if (request == null) break;
      replies.send((number, server.answer(request as Q)));
    }
    return server.result;
  });
}
