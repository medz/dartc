part of 'io.dart';

/// Takes bytes, and text that it encodes.
abstract interface class IOSink implements StreamSink<List<int>>, StringSink {
  /// A sink that gives all to [target].
  factory(StreamConsumer<List<int>> target, {Encoding encoding = utf8}) =>
      _IOSink(target, encoding);

  /// What encodes text.
  late Encoding encoding;

  /// Adds the low eight bits of each number.
  @override
  void add(List<int> data);
  @override
  void write(Object? object);
  @override
  void writeAll(Iterable objects, [String separator = '']);
  @override
  void writeln([Object? object = '']);
  @override
  void writeCharCode(int charCode);
  @override
  void addError(error, [StackTrace? stackTrace]);

  /// Adds what [stream] gives. Nothing else can be added until it ends.
  @override
  Future addStream(Stream<List<int>> stream);

  /// Completes when the target has taken all so far.
  Future flush();
  @override
  Future close();

  /// Completes when the sink is closed, or with the first error.
  @override
  Future get done;
}

/// Turns additions into streams for a consumer.
base class _Sink<T>(final StreamConsumer<T> _target) implements StreamSink<T> {
  final _done = Completer<void>();

  /// Takes the additions since the last flush, and completes [_delivery] once
  /// the target has them.
  StreamController<T>? _additions;
  Future<void> _delivery = Future.value();

  var _isBound = false;
  var _isClosed = false;

  void _checkFree() {
    if (_isBound) throw StateError('The sink is bound to a stream');
  }

  /// Whether the sink takes more. After an error it ignores it.
  bool _accepts() {
    _checkFree();
    if (_isClosed) throw StateError('The sink is closed');
    return !_done.isCompleted;
  }

  StreamController<T> _open() {
    if (_additions case final additions?) return additions;
    final additions = _additions = StreamController(sync: true);
    _delivery = _deliver(additions.stream);
    return additions;
  }

  Future<void> _deliver(Stream<T> stream) {
    final delivery = _target.addStream(stream);
    // `done` has the error for those who do not ask for this delivery.
    return delivery.then<void>((_) {}, onError: _fail)..ignore();
  }

  /// Gives nothing more to the target.
  Never _fail(Object error, StackTrace trace) {
    if (!_done.isCompleted) _done.completeError(error, trace);
    Error.throwWithStackTrace(error, trace);
  }

  @override
  void add(T data) {
    if (_accepts()) _open().add(data);
  }

  @override
  void addError(error, [StackTrace? stackTrace]) {
    if (_accepts()) _open().addError(error, stackTrace);
  }

  @override
  Future addStream(Stream<T> stream) {
    if (!_accepts()) return Future.value(this);
    _isBound = true;
    return _settle()
        .then((_) => _target.addStream(stream))
        .whenComplete(() => _isBound = false)
        .then((_) => this);
  }

  /// Ends what is being delivered.
  Future<void> _settle() {
    _additions?.close();
    _additions = null;
    return _delivery;
  }

  Future flush() {
    _checkFree();
    _isBound = _additions != null;
    return _drain().whenComplete(() => _isBound = false).then((_) => this);
  }

  /// Completes when the target has taken all.
  Future<void> _drain() => _settle();

  @override
  Future close() {
    _checkFree();
    if (!_isClosed) {
      _isClosed = true;
      _settle()
          .whenComplete(_target.close)
          .then<void>(
            (_) {
              if (!_done.isCompleted) _done.complete();
            },
            onError: (Object error, StackTrace trace) {
              if (!_done.isCompleted) _done.completeError(error, trace);
            },
          );
    }
    return done;
  }

  @override
  Future get done => _done.future;
}

base class _IOSink(super._target, @override var Encoding encoding)
    extends _Sink<List<int>>
    implements IOSink {
  @override
  void write(Object? object) {
    final text = '$object';
    if (text.isNotEmpty) add(encoding.encode(text));
  }

  @override
  void writeAll(Iterable objects, [String separator = '']) {
    var isFirst = true;
    for (final Object? object in objects) {
      if (!isFirst) write(separator);
      isFirst = false;
      write(object);
    }
  }

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));
}
