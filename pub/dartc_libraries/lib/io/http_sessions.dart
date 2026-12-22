part of 'io.dart';

/// The sessions of a server.
final class _Sessions() {
  static const _cookie = 'DARTSESSID';

  final _all = <String, _HttpSession>{};
  Duration _timeout = const Duration(minutes: 20);
  var _isClosed = false;

  /// The session that [cookies] name, or a new one.
  _HttpSession _of(List<Cookie> cookies) {
    for (final cookie in cookies) {
      if (cookie.name != _cookie) continue;
      if (_all[cookie.value] case final session?) {
        return session
          .._isNew = false
          .._renew();
      }
    }
    final random = Random.secure();
    final id = [
      for (var i = 0; i < 4; i++)
        random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
    ].join();
    return _all[id] = _HttpSession(this, id).._renew();
  }

  void _close() {
    _isClosed = true;
    for (final session in _all.values) {
      session._limit?.cancel();
    }
  }
}

final class _HttpSession(final _Sessions _sessions, @override final String id)
    extends MapBase<Object?, Object?>
    implements HttpSession {
  final _values = <Object?, Object?>{};

  @override
  bool get isNew => _isNew;
  var _isNew = true;

  var _isOver = false;
  Timer? _limit;
  void Function()? _onTimeout;

  @override
  set onTimeout(void Function() callback) => _onTimeout = callback;

  /// Starts the time again after which the session ends.
  void _renew() {
    _limit?.cancel();
    if (_sessions._isClosed) return;
    _limit = Timer(_sessions._timeout, () {
      destroy();
      _onTimeout?.call();
    });
  }

  @override
  void destroy() {
    _isOver = true;
    _limit?.cancel();
    _sessions._all.remove(id);
  }

  @override
  Iterable<Object?> get keys => _values.keys;
  @override
  Object? operator [](Object? key) => _values[key];
  @override
  void operator []=(Object? key, Object? value) => _values[key] = value;
  @override
  Object? remove(Object? key) => _values.remove(key);
  @override
  void clear() => _values.clear();
}
