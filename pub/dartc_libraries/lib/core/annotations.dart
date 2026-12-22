part of 'core.dart';

/// Tells that a feature will be removed, with a message for its users.
class Deprecated {
  final String? message;

  const Deprecated(this.message);
  const Deprecated.implement([this.message]);
  const Deprecated.extend([this.message]);
  const Deprecated.subclass([this.message]);
  const Deprecated.instantiate([this.message]);
  const Deprecated.mixin([this.message]);
  const Deprecated.optional([this.message]);

  String toString() => 'Deprecated feature: $message';
}

const Deprecated deprecated = Deprecated('next release');

final class _Override {
  const _Override();
}

const Object override = _Override();

/// A hint for tools, which each tool reads by [name].
final class pragma {
  final String name;
  final Object? options;

  const factory pragma(String name, [Object? options]) = pragma._;
  const pragma._(this.name, [this.options]);
}
