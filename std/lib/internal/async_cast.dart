// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_internal";

// Casting wrappers for asynchronous classes.

class CastStream<S, T> extends Stream<T> {
  final Stream<S> _source;
  CastStream(this._source);
  external bool get isBroadcast ;

  external StreamSubscription<T> listen(
    void Function(T data)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;







  external Stream<R> cast<R>() ;
}

class CastStreamSubscription<S, T> implements StreamSubscription<T> {
  final StreamSubscription<S> _source;










  CastStreamSubscription(this._source) ;



  external Future cancel() ;

  external void onData(void Function(T data)? handleData) ;





  external void onError(Function? handleError) ;

















  external void onDone(void handleDone()?) ;

























  external void pause([Future? resumeSignal]) ;



  external void resume() ;



  external bool get isPaused ;

  external Future<E> asFuture<E>([E? futureValue]) ;
}

class CastStreamTransformer<SS, ST, TS, TT>
    extends StreamTransformerBase<TS, TT> {
  final StreamTransformer<SS, ST> _source;
  CastStreamTransformer(this._source);

  external StreamTransformer<RS, RT> cast<RS, RT>() ;

  external Stream<TT> bind(Stream<TS> stream) ;

}

class CastConverter<SS, ST, TS, TT> extends Converter<TS, TT> {
  final Converter<SS, ST> _source;
  CastConverter(this._source);

  external TT convert(TS input) ;

  // cast is inherited from Converter.

  external Stream<TT> bind(Stream<TS> stream) ;


  external Converter<RS, RT> cast<RS, RT>() ;
}
