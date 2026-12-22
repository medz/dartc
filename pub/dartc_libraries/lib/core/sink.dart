part of 'core.dart';

abstract interface class Sink<T> {
  void add(T data);
  void close();
}
