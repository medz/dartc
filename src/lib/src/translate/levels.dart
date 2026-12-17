import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'types.dart';

/// One class or mixin whose members the objects of a class have.
///
/// A class has a level of its own, after one for each of its mixins, after
/// those of its superclass. Levels are told apart by themselves.
final class Level._(
  /// The class that declares this level.
  final InterfaceElement class_,

  /// What its members are declared by, as a type made of the type parameters
  /// of [class_].
  final InterfaceType type,
  final Level? superLevel, {

  /// The position in [class_]'s `with` clause for a mixin level.
  final int? mixinIndex,
}) {
  InterfaceElement get element => type.element;
  bool get isMixin => mixinIndex != null;

  /// This level and those after which it comes.
  Iterable<Level> get chain sync* {
    for (Level? found = this; found != null; found = found.superLevel) {
      yield found;
    }
  }
}

/// The levels of the program's classes.
final class LevelTable() {
  final _levels = <InterfaceElement, Level>{};

  /// The level of [class_] itself.
  Level of(InterfaceElement class_) => _levels[class_] ??= _make(class_);

  Level _make(InterfaceElement class_) {
    final superclass = class_.supertype?.element;
    Level? found = switch (superclass) {
      ClassElement() when class_ is EnumElement => of(
        superclass.library.classForRole('enumeration'),
      ),
      ClassElement() => of(superclass),
      _ => null,
    };
    for (final (index, mixin) in class_.mixins.indexed) {
      for (final type in _declaring(mixin)) {
        found = Level._(class_, type, found, mixinIndex: index);
      }
    }
    return Level._(class_, class_.thisType, found);
  }

  /// What declares the members of [mixin], which can be a name for others.
  static Iterable<InterfaceType> _declaring(InterfaceType mixin) {
    final element = mixin.element;
    return element is ClassElement && element.isMixinApplication
        ? mixin.mixins.expand(_declaring)
        : [mixin];
  }
}
