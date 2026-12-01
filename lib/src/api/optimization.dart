/// What can be left out.
enum Optimization() {
  /// Calls of the only function that can be called are direct.
  devirtualize,

  /// Calls of small functions are replaced by their bodies.
  inline,

  /// Tests of types that the classes of objects decide are answered.
  decideTypes,
}
