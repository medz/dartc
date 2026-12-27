part of 'core.dart';

abstract interface class Type {
  int get hashCode;
  bool operator ==(Object other);
  String toString();
}

/// The arguments of a type. Its form tells how many there are.
typedef _Types = Storage<_RuntimeType>;

/// What a type is besides its arguments. The compiler makes one form for each
/// declaration and for each shape of functions and records.
final class const _TypeForm(
  final _TypeSort _sort,
  final int _hash,

  /// The name of a class.
  final String _name,

  /// This says something only of functions and records.
  final _Shape _shape,

  /// These name the type parameters of a class by their numbers. A type
  /// parameter that a subtype test made has the bounds of all made with it.
  final _Types _supertypes,
);

/// What a function takes or a record holds, but for the types.
final class const _Shape(
  /// The names of the last fields or parameters.
  final _UnmodifiableList<String> _names,

  /// How many fields or parameters come before the ones with [_names], and how
  /// many of these a call has to give. A name in [_required] has to be given.
  final int _positional,
  final int _needed,
  final _UnmodifiableList<bool> _required,

  /// How many type parameters a function has.
  final int _parameters,
);

enum _TypeSort {
  top,
  bottom,
  nothing,
  object,
  futureOr,
  function,
  record,
  declared,
  functionShape,
  recordShape,

  /// A type parameter, whose number is the hash code of the form. Those of
  /// functions have negative ones, from the innermost function outwards. So a
  /// function type is the same inside another one.
  parameter,
}

/// A type at run time, in its normal form. The arguments of a function are its
/// result, the types of its parameters and the bounds of its type parameters.
final class _RuntimeType(
  final _TypeForm _form,
  final _Types _arguments,

  /// The last bit tells whether the type takes null.
  final int hashCode,
) implements Type {
  /// The first tag, and how many there are from it on, whose values the
  /// compiler knows to have the type. The upper half of the count tells of
  /// another such range.
  int _first = 0;
  int _classes = 0;

  /// The first tags of all further ranges, each in the upper half of a word
  /// with the count in the lower one. Values without one of all these tags can
  /// have the type as well, but none of a class that is not generic and has no
  /// generic supertype.
  Storage<int> _others = Storage.empty();

  bool get _isNullable => hashCode & 1 != 0;

  // The compiler emits a single constant for each normalized type.
  bool operator ==(Object other) =>
      identical(this, other) ||
      makesTypes() && other is _RuntimeType && _isSameType(this, other);

  String toString() => typeText(this);
}

/// Whether [tag] is in one of the ranges of [type] after the first two.
bool _isInOthers(_RuntimeType type, int tag) {
  final others = type._others;
  for (var i = 0; i < others.length; i++) {
    final at = tag - (others[i] >>> 32);
    if (at >= 0 && at < others[i] & 0xffffffff) return true;
  }
  return false;
}

bool _isFutureOr(_RuntimeType type) =>
    hasFutureOr() && type._form._sort == .futureOr;

bool _isSameType(_RuntimeType a, _RuntimeType b) {
  if (identical(a, b)) return true;
  if (!identical(a._form, b._form) || a._isNullable != b._isNullable) {
    return false;
  }
  for (var i = 0; i < a._arguments.length; i++) {
    if (!_isSameType(a._arguments[i], b._arguments[i])) return false;
  }
  return true;
}

/// The types made lately, by the last bits of their hash codes. Programs make
/// few types but these very often, and what has them holds them, so they are
/// shared. Each isolate has its own.
final class _MadeTypes {
  final slots = Storage<_RuntimeType?>(_lastMade + 1);
}

_MadeTypes? _made;
const _lastMade = 0xff;
const _hashFactor = 0x9e3779b97f4a7c1;

/// The type of [form] with [arguments] in their normal forms.
/// [Normalization](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/normalization.md)
_RuntimeType _madeType(_TypeForm form, _Types arguments, bool isNullable) {
  if (hasFutureOr() && form._sort == .futureOr) {
    return _madeFutureOr(form, arguments[0], isNullable);
  }
  var hash = form._hash;
  for (var i = 0; i < arguments.length; i++) {
    hash = (hash ^ arguments[i].hashCode) * _hashFactor;
    hash ^= hash >>> 29;
  }
  hash = _marked(hash, isNullable);
  final known = _made?.slots[hash & _lastMade];
  if (known != null && identical(known._form, form) && known.hashCode == hash) {
    for (var i = 0; ; i++) {
      if (i == arguments.length) return known;
      if (!identical(known._arguments[i], arguments[i])) break;
    }
  }
  return _newType(form, arguments, hash);
}

/// [hash] for a type that takes null if it [isNullable].
int _marked(int hash, bool isNullable) => hash & ~1 | (isNullable ? 1 : 0);

/// As [_madeType] for the arguments [a] and, if the form has two, [b]. It is
/// not for FutureOr. Only a type that was not made lately takes a list.
_RuntimeType _madeOf(
  _TypeForm form,
  _RuntimeType a,
  _RuntimeType? b,
  bool isNullable,
) {
  var hash = (form._hash ^ a.hashCode) * _hashFactor;
  hash ^= hash >>> 29;
  if (b != null) {
    hash = (hash ^ b.hashCode) * _hashFactor;
    hash ^= hash >>> 29;
  }
  hash = _marked(hash, isNullable);
  final known = _made?.slots[hash & _lastMade];
  if (known != null &&
      identical(known._form, form) &&
      known.hashCode == hash &&
      identical(known._arguments[0], a) &&
      (b == null || identical(known._arguments[1], b))) {
    return known;
  }
  final count = b == null ? 1 : 2, slots = _Types(count);
  slots[0] = a;
  if (b != null) slots[1] = b;
  return _newType(form, slots, hash);
}

/// A type that [_madeType] and [_madeOf] find from now on.
_RuntimeType _newType(_TypeForm form, _Types arguments, int hash) {
  final type = _RuntimeType(form, arguments, hash);
  return (_made ??= _MadeTypes()).slots[hash & _lastMade] = type;
}

/// FutureOr of [own], where [form] is that of FutureOr.
_RuntimeType _madeFutureOr(_TypeForm form, _RuntimeType own, bool isNullable) {
  switch (own._form._sort) {
    case .top:
      return own;
    case .object:
      return isNullable ? _nullableType(own) : own;
    case .bottom || .nothing:
      return _madeOf(
        form._supertypes[0]._form,
        own,
        null,
        isNullable || own._form._sort == .nothing,
      );
    default:
      final isMore = isNullable && !_acceptsNull(own);
      return _covering(_madeOf(form, own, null, isMore), own);
  }
}

/// [type] or null. Values that are known to have [type] have this too.
_RuntimeType _nullableType(_RuntimeType type) {
  if (_acceptsNull(type)) return type;
  if (type._form._sort == .bottom) return type._form._supertypes[0];
  return _covering(_madeType(type._form, type._arguments, true), type);
}

/// [made], which all values of [type] have too. An equal type can have no
/// tags, but those of this one hold for all.
_RuntimeType _covering(_RuntimeType made, _RuntimeType type) {
  if (type._classes > 0) {
    made
      .._first = type._first
      .._classes = type._classes
      .._others = type._others;
  }
  return made;
}

/// [type] with [arguments] for the type parameters that it names. They are
/// closed types where [type] has a function in it, whose own type parameters
/// keep their numbers.
_RuntimeType _boundType(_RuntimeType type, _Types arguments) {
  final form = type._form;
  if (form._sort == .parameter) {
    if (form._hash < 0) return type;
    final own = arguments[form._hash];
    return type._isNullable ? _nullableType(own) : own;
  }
  final own = type._arguments, slots = _Types(own.length);
  if (own.length == 0) return type;
  for (var i = 0; i < own.length; i++) {
    slots[i] = _boundType(own[i], arguments);
  }
  return _madeType(form, slots, type._isNullable);
}

/// [type], where a parameter stands for the type that [object] holds in the
/// field of that number. The compiler gives a type that names any a negative
/// [_RuntimeType._first].
///
/// This reads the fields as elements, since only a run tells their numbers. The
/// optimizer takes no element for a field, so it holds only for these: the
/// fields for types get their words where the object is made and never others.
_RuntimeType _typeWithin(_RuntimeType type, _Types object) {
  if (type._first >= 0) return type;
  final form = type._form;
  if (form._sort == .parameter) {
    // Elements start two words later than fields.
    final own = object[form._hash - 2];
    return type._isNullable ? _nullableType(own) : own;
  }
  final own = type._arguments;
  if (own.length <= 2 && !(hasFutureOr() && form._sort == .futureOr)) {
    return _madeOf(
      form,
      _typeWithin(own[0], object),
      own.length == 1 ? null : _typeWithin(own[1], object),
      type._isNullable,
    );
  }
  final slots = _Types(own.length);
  for (var i = 0; i < own.length; i++) {
    slots[i] = _typeWithin(own[i], object);
  }
  return _madeType(form, slots, type._isNullable);
}

/// Whether [type] is a subtype of [wanted], where a parameter stands for what
/// [_typeWithin] takes from [object]. The types of one class differ only in
/// their arguments, and most supertypes name each parameter alone, as
/// `List<E>` does. This makes no type for those.
bool _isSubtypeWithin(_RuntimeType type, _Types object, _RuntimeType wanted) {
  final own = type._arguments, isSame = identical(type._form, wanted._form);
  final wide = isSame ? type : _plainSupertype(type._form, wanted._form);
  if (wide == null) return _isSubtype(_typeWithin(type, object), wanted);
  final named = wide._arguments;
  for (var i = 0; i < named.length; i++) {
    final given = own[isSame ? i : named[i]._form._hash];
    final held = _typeWithin(given, object), other = wanted._arguments[i];
    if (!identical(held, other) && !_isSubtype(held, other)) return false;
  }
  return true;
}

/// The supertype of [form] that is of [wanted], if there is one and each of
/// its arguments is only a parameter of the class.
_RuntimeType? _plainSupertype(_TypeForm form, _TypeForm wanted) {
  for (var i = 0; i < form._supertypes.length; i++) {
    final type = form._supertypes[i];
    if (!identical(type._form, wanted)) continue;
    final arguments = type._arguments;
    for (var j = 0; j < arguments.length; j++) {
      final argument = arguments[j];
      if (argument._form._sort != .parameter || argument._isNullable) {
        return null;
      }
    }
    return type;
  }
  return null;
}

/// Future with the argument of [type], which is a FutureOr.
_RuntimeType _futureOf(_RuntimeType type) =>
    _madeOf(type._form._supertypes[0]._form, type._arguments[0], null, false);

bool _acceptsNull(_RuntimeType type) =>
    type._isNullable ||
    switch (type._form._sort) {
      .top || .nothing => true,
      .futureOr when hasFutureOr() => _acceptsNull(type._arguments[0]),
      _ => false,
    };

/// [Subtyping](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/subtyping.md#L130-L256)
bool _isSubtype(_RuntimeType a, _RuntimeType b) {
  if (identical(a, b)) return true;
  final from = a._form._sort, to = b._form._sort;
  if (to == .top || from == .bottom) return true;
  if (!(hasFutureOr() && from == .futureOr) &&
      _acceptsNull(a) &&
      !_acceptsNull(b))
    return false;
  if (to == .object && b._isNullable) return true;
  switch (from) {
    case .top:
      return hasFutureOr() && to == .futureOr && _isSubtype(a, b._arguments[0]);
    case .nothing:
      return true;
    case .futureOr when hasFutureOr():
      return (!a._isNullable || _acceptsNull(b)) &&
          _isSubtype(a._arguments[0], b) &&
          _isSubtype(_futureOf(a), b);
    default:
      return _isPresentSubtype(a, b);
  }
}

/// Whether the values of [a] but null have the type [b].
bool _isPresentSubtype(_RuntimeType a, _RuntimeType b) {
  final form = a._form, wide = b._form;
  // A type parameter is a subtype of its bound.
  if (hasGenericFunctions() && form._sort == .parameter) {
    return identical(form, wide) ||
        _isSubtype(form._supertypes[form._hash], b) ||
        hasFutureOr() &&
            wide._sort == .futureOr &&
            _isPresentSubtype(a, b._arguments[0]);
  }
  if (wide._sort == .functionShape) {
    return form._sort == .functionShape && _isFunctionSubtype(a, b);
  }
  // Most types that a check compares are of one class.
  if (identical(form, wide)) {
    for (var i = 0; i < a._arguments.length; i++) {
      if (!_isSubtype(a._arguments[i], b._arguments[i])) return false;
    }
    return true;
  }
  switch (wide._sort) {
    case .top || .object:
      return true;
    case .futureOr when hasFutureOr():
      return _isPresentSubtype(a, b._arguments[0]) ||
          _isPresentSubtype(a, _futureOf(b));
    case .function when form._sort == .functionShape:
      return true;
    case .record when form._sort == .recordShape:
      return true;
    default:
      for (var i = 0; i < form._supertypes.length; i++) {
        final type = form._supertypes[i];
        if (identical(type._form, wide)) {
          final own = type._arguments;
          for (var j = 0; j < own.length; j++) {
            final argument = _boundType(own[j], a._arguments);
            if (!_isSubtype(argument, b._arguments[j])) return false;
          }
          return true;
        }
      }
      return false;
  }
}

bool _isFunctionSubtype(_RuntimeType a, _RuntimeType b) {
  final own = a._form._shape, other = b._form._shape;
  if (own._parameters != other._parameters ||
      own._needed > other._needed ||
      own._positional < other._positional) {
    return false;
  }
  if (hasGenericFunctions() && own._parameters > 0) {
    final parameters = _newParameters(own);
    a = _openedType(a, parameters, -own._parameters);
    b = _openedType(b, parameters, -own._parameters);
    if (!_setBounds(parameters, a, b)) return false;
  }
  for (var i = 0; i <= other._positional; i++) {
    final given = b._arguments[i], taken = a._arguments[i];
    if (!(i == 0 ? _isSubtype(taken, given) : _isSubtype(given, taken))) {
      return false;
    }
  }
  var found = 0;
  for (var i = 0; i < own._names.length; i++) {
    var at = other._names.length;
    while (--at >= 0 && other._names._at(at) != own._names._at(i)) {}
    if (at < 0) {
      if (own._required._at(i)) return false;
      continue;
    }
    found++;
    if (own._required._at(i) && !other._required._at(at) ||
        !_isSubtype(
          b._arguments[1 + other._positional + at],
          a._arguments[1 + own._positional + i],
        )) {
      return false;
    }
  }
  return found == other._names.length;
}

/// Types for the type parameters of a function of [shape]. Two functions are
/// compared with the same ones, which are closed types and so mean the same
/// inside another function. [_setBounds] gives them their bounds.
_Types _newParameters(_Shape shape) {
  final count = shape._parameters;
  final slots = _Types(count);
  final bounds = _Types(count);
  for (var i = 0; i < count; i++) {
    final own = _TypeForm(.parameter, i, '', shape, bounds);
    slots[i] = _RuntimeType(own, Storage.empty(), 2 * i);
  }
  return slots;
}

/// [type] with [parameters] for those of the function around it, which come
/// after the [inner] ones of the functions in between.
_RuntimeType _openedType(_RuntimeType type, _Types parameters, int inner) {
  final form = type._form;
  if (form._sort == .parameter) {
    if (form._hash >= -inner) return type;
    final own = parameters[parameters.length + inner + form._hash];
    return type._isNullable ? _nullableType(own) : own;
  }
  final own = type._arguments, slots = _Types(own.length);
  if (own.length == 0) return type;
  inner += form._shape._parameters;
  for (var i = 0; i < own.length; i++) {
    slots[i] = _openedType(own[i], parameters, inner);
  }
  return _madeType(form, slots, type._isNullable);
}

/// Gives [parameters] their bounds in the function [a], if they have equal ones
/// in [b].
/// [Generic function types](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/subtyping.md#L226-L256)
bool _setBounds(_Types parameters, _RuntimeType a, _RuntimeType b) {
  final count = parameters.length, bounds = parameters[0]._form._supertypes;
  final last = a._arguments.length - count, end = b._arguments.length - count;
  for (var i = 0; i < count; i++) {
    bounds[i] = a._arguments[last + i];
  }
  for (var i = 0; i < count; i++) {
    final one = a._arguments[last + i], another = b._arguments[end + i];
    if (!_isSubtype(one, another) || !_isSubtype(another, one)) return false;
  }
  return true;
}

/// The text of [type], which only its shape decides, so equal types have the
/// same one. A function names its type parameters by number, after as many of
/// the functions around it as [outer] says.
String _describeType(_RuntimeType type, int outer) {
  final form = type._form, types = type._arguments, sort = form._sort;
  final shape = form._shape;
  if (sort == .parameter) return _orNull('T${outer + form._hash}', type);
  final isFunction = sort == .functionShape;
  final isClass = !isFunction && sort != .recordShape;
  if (isClass && types.length == 0) return _orNull(form._name, type);
  final all = outer + shape._parameters, end = types.length - shape._parameters;
  final first = isFunction ? 1 : 0, named = end - shape._names.length;
  var text = isClass ? '${form._name}<' : '(', close = isClass ? '>' : ')';
  if (hasGenericFunctions() && shape._parameters != 0) {
    text = '';
    for (var i = end; i < types.length; i++) {
      text += '${i == end ? '<' : ', '}T${outer + i - end}';
      final bound = types[i];
      // This is the bound of a parameter that declares none.
      if (bound._form._sort != .object || !bound._isNullable) {
        text += ' extends ${_describeType(bound, all)}';
      }
    }
    text += '>(';
  }
  for (var i = first; i < end; i++) {
    if (i > first) text += ', ';
    if (i >= named) {
      if (i == named) {
        text += '{';
        close = '})';
      }
      if (isFunction && shape._required._at(i - named)) text += 'required ';
    } else if (isFunction && i == first + shape._needed) {
      text += '[';
      close = '])';
    }
    text += _describeType(types[i], all);
    if (i >= named) text += ' ${shape._names._at(i - named)}';
  }
  if (sort == .recordShape && end == 1 && named == 1) close = ',)';
  text += close;
  if (!isFunction) return _orNull(text, type);
  text += ' => ${_describeType(types[0], all)}';
  return type._isNullable ? '($text)?' : text;
}

String _orNull(String text, _RuntimeType type) =>
    type._isNullable ? '$text?' : text;

/// The declaration of a function with the [type] of this text, where [name]
/// stands for the word Function. It starts with a period for a constructor, as
/// the result is its class, or with a space if that is not so. `static ` can be
/// before it.
String _describeFunction(String type, String name) {
  final end = _endOfParameters(type), first = _unitAt(name, 0);
  final parameters = _textBetween(type, 0, end);
  if (first == 0x20) return '${_textBetween(name, 1, name.length)}$parameters';
  var result = _textBetween(type, end + 4, type.length);
  final open = _unitAt(result, 0);
  if (open == 0x28 || open == 0x3c) {
    // Nothing follows a record, and a question mark one that takes null.
    final inner = _endOfParameters(result);
    if (inner < result.length && _unitAt(result, inner) == 0x20) {
      result = '($result)';
    }
  }
  if (first == 0x2e) return '$result$name$parameters';
  if (name.length > 7 && _unitAt(name, 6) == 0x20) {
    return 'static $result ${_textBetween(name, 7, name.length)}$parameters';
  }
  return '$result $name$parameters';
}

/// Where the parameters of a function end that [type] starts with, or the
/// parentheses that it starts with.
int _endOfParameters(String type) {
  for (var i = 0, depth = 0; ; i++) {
    switch (_unitAt(type, i)) {
      case 0x28 || 0x3c: // ( and <
        depth++;
      case 0x29: // )
        if (--depth == 0) return i + 1;
      case 0x3e when _unitAt(type, i - 1) != 0x3d: // > but not =>
        depth--;
    }
  }
}
