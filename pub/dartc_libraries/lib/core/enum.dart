part of 'core.dart';

abstract interface class Enum {
  int get index;
  external static int compareByIndex<T extends Enum>(T value1, T value2);
  external static int compareByName<T extends Enum>(T value1, T value2);
}

extension EnumName on Enum {
  external String get name;
}

extension EnumByName<T extends Enum> on Iterable<T> {
  external T byName(String name);
  external Map<String, T> asNameMap();
}
