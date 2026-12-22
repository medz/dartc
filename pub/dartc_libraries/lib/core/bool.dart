part of 'core.dart';

final class bool {
  external const factory bool.fromEnvironment(
    String name, {
    bool defaultValue = false,
  });
  external const factory bool.hasEnvironment(String name);

  static bool parse(String source, {bool caseSensitive = true}) =>
      tryParse(source, caseSensitive: caseSensitive) ??
      (throw FormatException('Invalid boolean', source, 0));

  static bool? tryParse(String source, {bool caseSensitive = true}) =>
      switch (caseSensitive ? source : source.toLowerCase()) {
        'true' => true,
        'false' => false,
        _ => null,
      };

  external bool operator &(bool other);
  external bool operator |(bool other);
  external bool operator ^(bool other);

  int get hashCode => this ? 1231 : 1237;

  String toString() => this ? 'true' : 'false';
}
