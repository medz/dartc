import 'dart:typed_data';

/// A version of the language, which every library has one of. What an older one
/// lacks and would only be refused is allowed all the same. Only what it gives
/// another meaning, or allows and a later one does not, asks for it.
extension type const LanguageVersion._(int _number) {
  const new(int major, int minor) : this._(major << 10 | minor);

  static const latest = LanguageVersion(3, 14);

  int get major => _number >> 10;
  int get minor => _number & 0x3ff;

  bool operator <(LanguageVersion other) => _number < other._number;

  /// Whether a type without `?` has no null. Nothing older is read.
  bool get hasNullSafety => _isFrom(2, 12);

  /// Whether a function with type parameters can be a type argument or a bound.
  bool get hasGenericArguments => _isFrom(2, 14);

  /// Whether an argument that is a function knows what those in front of it told
  /// about its parameters.
  bool get hasHorizontalInference => _isFrom(2, 18);

  /// Whether `case` has a pattern, and classes tell what others can do with
  /// them.
  bool get hasPatterns => _isFrom(3, 0);
  bool get hasClassModifiers => _isFrom(3, 0);

  /// Whether `:` can stand in front of the default of a parameter.
  bool get hasColonDefaults => !_isFrom(3, 0);

  /// Whether a private final field can be known to have a better type.
  bool get hasFieldPromotion => _isFrom(3, 2);

  /// Whether `_` declares nothing, except in a pattern, where it never did.
  bool get hasWildcards => _isFrom(3, 7);

  /// Whether the bound of a type parameter helps to find its argument.
  bool get infersFromBounds => _isFrom(3, 7);

  /// Whether nothing is reached any more behind a test for null of a value
  /// whose type has none. Before, that value could still be null.
  bool get trustsTypes => _isFrom(3, 9);

  /// Whether `final` and `var` in front of a parameter declare a field, and
  /// `factory` is no name of a method.
  bool get hasPrimaryConstructors => _isFrom(3, 13);

  bool _isFrom(int major, int minor) => _number >= major << 10 | minor;

  /// The version that [source] asks for in a comment in front of [end], where
  /// its first token is, as in `// @dart = 2.19`, or null.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.8/language-versioning/feature-specification.md#L91-L133)
  static LanguageVersion? of(Uint8List source, int end) {
    final found = _comment.firstMatch(.fromCharCodes(source, 0, end));
    return found == null
        ? null
        : LanguageVersion(int.parse(found[1]!), int.parse(found[2]!));
  }

  static final _comment = RegExp(
    r'^//[ \t]*@dart[ \t]*=[ \t]*(\d{1,3})\.(\d{1,3})[ \t]*$',
    multiLine: true,
  );
}
