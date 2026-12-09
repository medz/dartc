/// What can be left out.
enum Optimization() {
  /// Calls of the only function that can be called are direct.
  devirtualize,

  /// Calls of small functions are replaced by their bodies.
  inline,

  /// Tests of types that the classes of objects decide are answered.
  decideTypes,

  /// Simplifies lowered code and shares repeated native dispatch lookups.
  foldLir,

  /// Fields of objects whose identity stays in their function become locals.
  scalarReplace,

  /// Simplifies functions compiled through SSA MIR before they are lowered.
  simplifyMir,
}
