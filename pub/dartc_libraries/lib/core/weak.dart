part of 'core.dart';

final class Expando<T extends Object> {
  external final String? name;
  external Expando([String? name]);
  external String toString();
  external T? operator [](Object object);
  external void operator []=(Object object, T? value);
}

abstract final class WeakReference<T extends Object> {
  external factory WeakReference(T target);
  T? get target;
}

abstract final class Finalizer<T> {
  external factory Finalizer(void Function(T) callback);
  void attach(Object value, T finalizationToken, {Object? detach});
  void detach(Object detach);
}
