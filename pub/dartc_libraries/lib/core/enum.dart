part of 'core.dart';

abstract interface class Enum {
  int get index;

  static int compareByIndex<T extends Enum>(T value1, T value2) =>
      value1.index - value2.index;
  static int compareByName<T extends Enum>(T value1, T value2) =>
      value1.name.compareTo(value2.name);
}

extension EnumName on Enum {
  external String get name;
}

extension EnumByName<T extends Enum> on Iterable<T> {
  T byName(String name) {
    for (final value in this) {
      if (value.name == name) return value;
    }
    throw ArgumentError.value(name, 'name', 'No enum value with that name');
  }

  Map<String, T> asNameMap() => {for (final value in this) value.name: value};
}
