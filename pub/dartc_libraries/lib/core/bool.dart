part of 'core.dart';

final class bool {
  external const factory bool.fromEnvironment(
    String name, {
    bool defaultValue = false,
  });
  external const factory bool.hasEnvironment(String name);
  external static bool parse(String source, {bool caseSensitive = true});
  external static bool? tryParse(String source, {bool caseSensitive = true});
  external int get hashCode;
  external bool operator &(bool other);
  external bool operator |(bool other);
  external bool operator ^(bool other);
  external String toString();
}
