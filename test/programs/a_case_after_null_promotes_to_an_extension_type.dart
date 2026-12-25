// official: Dart 3.14.0 gives `value` the type num after `int() && num()`, though that is no subtype of int, which it had by then (pkg/_fe_analyzer_shared/lib/src/flow_analysis/flow_analysis.dart).

// A case for null leaves a variable of type Object? with the type Object. An
// extension type that does not implement Object is no subtype of that, but it
// is one of the type that the switch read the variable with.

extension type Tagged._((Object?, int) _value) {
  factory Tagged(Object? value, int tag) => Tagged._((value, tag));

  int get tag => _value.$2;
}

String show(Tagged value) => 'tag ${value.tag}';

String expression(Object? value) => switch (value) {
  null => 'null',
  int() => 'int ${value.isEven}',
  Tagged() => show(value),
  _ => 'other',
};

String statement(Object? value) {
  switch (value) {
    case null:
      return 'null';
    case Tagged():
      return show(value);
    case String():
      return 'text ${value.length}';
  }
  return 'other';
}

String both(Object? value) => switch (value) {
  _? && Tagged() => show(value),
  _ => 'other',
};

/// A second pattern that every int matches takes nothing away.
bool keeps(Object? value) => switch (value) {
  int() && num() => value.isEven,
  _ => false,
};

void main() {
  for (final value in [null, 2, 'ab', Tagged('a', 1), 1.5]) {
    print(expression(value));
    print(statement(value));
    print(both(value));
    print(keeps(value));
  }
}
