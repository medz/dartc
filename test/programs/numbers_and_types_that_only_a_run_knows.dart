// The only tests of a type that a run knows are of values that are no objects.
bool isInt<T>(int value) => value is T;
bool isText<T>(String value) => value is T;
bool isTest<T>(bool Function(int) value) => value is T;

void main() {
  print([isInt<int>(1), isInt<num>(1), isInt<double>(1), isInt<Object>(1)]);
  print([isInt<Comparable<num>>(1), isInt<Comparable<String>>(1)]);
  print([isText<String>('a'), isText<Pattern>('a'), isText<num>('a')]);
  print([isText<Comparable<String>>('a'), isText<Comparable<int>>('a')]);
  print([
    isTest<Function>((_) => true),
    isTest<bool Function(num)>((_) => true),
  ]);
  print([isTest<Object Function(int)>((_) => true), isTest<num>((_) => true)]);
}
