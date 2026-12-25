/// The number of a type in a `Types`. Types are the same if their numbers are.
extension type const TypeId(int index) {
  static const none = TypeId(0);
  static const dynamicType = TypeId(1);
  static const voidType = TypeId(2);
  static const never = TypeId(3);
  static const nullType = TypeId(4);

  /// The place in a type schema that says nothing.
  static const unknown = TypeId(5);
}

/// The number of what a program declares, in the order of its sources.
extension type const DeclarationId(int index) {
  static const none = DeclarationId(0);

  bool get isNone => index == 0;
}

/// The number of a class, a mixin, an enum or an extension type.
extension type const ClassId(int index) implements DeclarationId {
  static const none = ClassId(0);
}

/// The number of a type parameter that a declaration has.
extension type const VariableId(int index) {}

/// The number of a constant in the constants of a program. Two constants are
/// identical if their numbers are the same.
extension type const ConstantId(int index) {
  static const none = ConstantId(0);

  /// The value of a parameter that is not known yet.
  static const unknown = ConstantId(1);
  static const nullValue = ConstantId(2);
  static const falseValue = ConstantId(3);
  static const trueValue = ConstantId(4);

  static ConstantId ofBool(bool value) => value ? trueValue : falseValue;
}
