/// A program that asks for the text of any object, but has no objects of
/// classes.
/// [Reference](https://api.dart.dev/dart-core/Error/safeToString.html)
library;

void main() {
  print(Error.safeToString((1, 2)).isEmpty);
  print(Error.safeToString(main).isEmpty);
}
