part of 'core.dart';

abstract final class Record {
  Type get runtimeType;
  int get hashCode;
  bool operator ==(Object other);
  String toString();
}
