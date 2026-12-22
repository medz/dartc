part of 'core.dart';

final class Null {
  factory Null._() => throw UnsupportedError('null is the only instance');

  int get hashCode => 0;
  String toString() => 'null';
}
