part of 'convert.dart';

/// Encodes data and decodes it again.
abstract mixin class const Codec<S, T>() {
  T encode(S input) => encoder.convert(input);

  S decode(T encoded) => decoder.convert(encoded);

  Converter<S, T> get encoder;
  Converter<T, S> get decoder;

  /// Encodes with this codec and then with [other].
  Codec<S, R> fuse<R>(Codec<T, R> other) => _FusedCodec(this, other);

  Codec<T, S> get inverted => _InvertedCodec(this);
}

final class const _FusedCodec<S, M, T>(
  final Codec<S, M> _first,
  final Codec<M, T> _second,
) extends Codec<S, T> {
  @override
  Converter<S, T> get encoder => _first.encoder.fuse(_second.encoder);

  @override
  Converter<T, S> get decoder => _second.decoder.fuse(_first.decoder);
}

final class const _InvertedCodec<T, S>(final Codec<S, T> _codec)
    extends Codec<T, S> {
  @override
  Converter<T, S> get encoder => _codec.decoder;

  @override
  Converter<S, T> get decoder => _codec.encoder;

  @override
  Codec<S, T> get inverted => _codec;
}
