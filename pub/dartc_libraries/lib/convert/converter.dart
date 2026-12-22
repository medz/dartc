part of 'convert.dart';

/// Converts data from one representation to another.
abstract mixin class const Converter<S, T>()
    implements StreamTransformerBase<S, T> {
  static Converter<TS, TT> castFrom<SS, ST, TS, TT>(Converter<SS, ST> source) =>
      _CastConverter<SS, ST, TS, TT>(source);

  T convert(S input);

  /// Converts with this converter and then with [other].
  Converter<S, TT> fuse<TT>(Converter<T, TT> other) =>
      _FusedConverter(this, other);

  /// A sink for the pieces of an input, whose results go to [sink].
  Sink<S> startChunkedConversion(Sink<T> sink) =>
      throw UnsupportedError('$this does not convert in chunks');

  @override
  Stream<T> bind(Stream<S> stream) =>
      Stream.eventTransformed(stream, (sink) => _ConverterEvents(this, sink));

  @override
  Converter<RS, RT> cast<RS, RT>() => castFrom<S, T, RS, RT>(this);
}

final class const _CastConverter<SS, ST, TS, TT>(
  final Converter<SS, ST> _source,
) extends Converter<TS, TT> {
  @override
  TT convert(TS input) => _source.convert(input as SS) as TT;

  @override
  Stream<TT> bind(Stream<TS> stream) => _source.bind(stream.cast()).cast();
}

final class const _FusedConverter<S, M, T>(
  final Converter<S, M> _first,
  final Converter<M, T> _second,
) extends Converter<S, T> {
  @override
  T convert(S input) => _second.convert(_first.convert(input));

  @override
  Sink<S> startChunkedConversion(Sink<T> sink) =>
      _first.startChunkedConversion(_second.startChunkedConversion(sink));
}

/// The events of a stream as the pieces of a conversion, whose results are
/// again events.
final class _ConverterEvents<S, T>(
  Converter<S, T> converter,
  final EventSink<T> _events,
) implements EventSink<S> {
  final Sink<S> _pieces;

  this : _pieces = converter.startChunkedConversion(_events);

  @override
  void add(S event) => _pieces.add(event);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _events.addError(error, stackTrace);

  @override
  void close() => _pieces.close();
}
