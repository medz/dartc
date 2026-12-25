/// The words in front of a declaration, and what its place says of it.
extension type const Modifiers(int bits) {
  static const none = Modifiers(0);
  static const external = Modifiers(1 << 0);
  static const static = Modifiers(1 << 1);
  static const abstract = Modifiers(1 << 2);
  static const covariant = Modifiers(1 << 3);
  static const late = Modifiers(1 << 4);
  static const isFinal = Modifiers(1 << 5);
  static const isConst = Modifiers(1 << 6);
  static const isVar = Modifiers(1 << 7);
  static const factory = Modifiers(1 << 8);
  static const getter = Modifiers(1 << 9);
  static const setter = Modifiers(1 << 10);
  static const operator = Modifiers(1 << 11);
  static const isAsync = Modifiers(1 << 12);

  /// `sync*`, and `async*` with [isAsync].
  static const generator = Modifiers(1 << 13);

  /// The constructor in the header of a class.
  static const primary = Modifiers(1 << 14);

  static const base = Modifiers(1 << 15);
  static const interface = Modifiers(1 << 16);
  static const sealed = Modifiers(1 << 17);
  static const mixin = Modifiers(1 << 18);

  /// `class A = B with C;`
  static const application = Modifiers(1 << 19);

  static const isRequired = Modifiers(1 << 20);
  static const optional = Modifiers(1 << 21);
  static const named = Modifiers(1 << 22);
  static const isThis = Modifiers(1 << 23);
  static const isSuper = Modifiers(1 << 24);
  static const deferred = Modifiers(1 << 25);

  Modifiers operator |(Modifiers other) => Modifiers(bits | other.bits);

  /// Whether all of these are in [others], too.
  bool isOnly(Modifiers others) => bits & ~others.bits == 0;

  bool has(Modifiers other) => bits & other.bits != 0;
}
