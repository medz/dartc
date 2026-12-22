part of 'developer.dart';

/// Where an object was created whose class asks to track that.
final class const CreationLocation._({
  required final String file,
  required final int line,
  required final int column,
  required final String? name,
}) {
  /// Not written yet: constructor calls do not pass their location.
  external static CreationLocation? of(Object? object);

  Map<String, Object?> toJsonMap() => {
    'file': file,
    'line': line,
    'column': column,
    'name': ?name,
  };

  @override
  String toString() => [?name, file, line, column].join(':');
}
