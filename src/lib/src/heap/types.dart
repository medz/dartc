// What types say about each other and about objects.
import 'machine.dart';
import 'objects.dart'
    show loadReference, newCoreArray, storeReference, unsafeCast;
import 'program.dart';
import 'type_objects.dart';

/// Where classes are that have been found to be of others, or 0.
int _found = 0;
const _foundCount = 1024;

/// Whether [value] is of [type].
bool isInstance(Object? value, RuntimeType type) {
  if (value == null) return isSubtype(const BasicType(nullKind), type);
  // What is not null has a nullable type if it has that type without null.
  if (type is NullableType) type = type.inner;
  // Of the basic types, only the top types and Object have such objects.
  if (type is BasicType) return type.kind <= objectKind;
  // The types of these are the same objects, and mostly known.
  if (value is int) {
    if (isSame(typeOf(value), type)) return true;
  } else if (value is String) {
    if (isSame(typeOf(value), type)) return true;
  } else if (value is double) {
    if (isSame(typeOf(value), type)) return true;
  } else if (value is bool) {
    if (isSame(typeOf(value), type)) return true;
  }
  return _isInstance(value, type);
}

bool _isInstance(Object value, RuntimeType type) {
  if (type is! InterfaceType || !_areTop(type.arguments)) {
    return isSubtype(typeOf(value), type);
  }
  // Only the class of the object matters then.
  if (_found == 0) _found = mapMemory(_foundCount * 8);
  final number = classNumber(value);
  final key = (number << 32 | type.number) + 1;
  final at = _found + ((number * 31 + type.number) & _foundCount - 1) * 8;
  if (_found != 0 && load64(at) == key) return true;
  final result = isSubtype(typeOf(value), type);
  if (result && _found != 0) store64(at, key);
  return result;
}

/// Types of generic objects made lately, so that the same type is not made
/// again for each test of such an object. The array keeps them, and so their
/// arguments, alive: an argument list found here is the same object.
Object? _madeTypes;
const _madeCount = 512;

/// The type of class [number] with [arguments].
InterfaceType interfaceType(int number, TypeArguments arguments) {
  final made = _madeTypes ??= newCoreArray<Object>('_List', _madeCount);
  final index = (number * 31 + (addressOf(arguments) >> 3)) & (_madeCount - 1);
  if (loadReference(made, index) case final InterfaceType found
      when found.number == number && isSame(found.arguments, arguments)) {
    return found;
  }
  final type = InterfaceType(number, arguments);
  storeReference(made, index, type);
  return type;
}

/// [type] or null.
RuntimeType nullable(RuntimeType type) {
  if (type is NullableType) return type;
  if (type is BasicType) {
    if (type.kind == objectKind) return const BasicType(anyKind);
    if (type.kind == neverKind) return const BasicType(nullKind);
    return type;
  }
  return NullableType(type);
}

/// [inner] or a future of it.
RuntimeType futureOr(RuntimeType inner) {
  if (_isTop(inner) || _isKind(inner, objectKind)) return inner;
  if (_isKind(inner, neverKind)) return _futureOf(inner);
  if (_isKind(inner, nullKind)) return NullableType(_futureOf(inner));
  return FutureOrType(inner);
}

RuntimeType _futureOf(RuntimeType inner) =>
    InterfaceType(futureNumber(), inner);

bool _areTop(TypeArguments? types) {
  while (types is TypeList) {
    if (!_isTop(types.head)) return false;
    types = types.tail;
  }
  return types == null || _isTop(_terminal(types));
}

bool _isTop(RuntimeType type) => type is BasicType && type.kind <= anyKind;
bool _isKind(RuntimeType type, int kind) =>
    type is BasicType && type.kind == kind;

bool isSubtype(RuntimeType a, RuntimeType b) {
  if (isSame(a, b) || _isTop(b) || _isKind(a, neverKind)) return true;
  if (_isTop(a)) return false;
  if (_isKind(a, nullKind)) {
    return b is NullableType ||
        _isKind(b, nullKind) ||
        b is FutureOrType && isSubtype(a, b.inner);
  }
  if (a is FutureOrType) {
    return isSubtype(_futureOf(a.inner), b) && isSubtype(a.inner, b);
  }
  if (a is NullableType) {
    return isSubtype(const BasicType(nullKind), b) && isSubtype(a.inner, b);
  }
  if (b is FutureOrType) {
    return isSubtype(a, b.inner) || isSubtype(a, _futureOf(b.inner));
  }
  if (b is NullableType) return isSubtype(a, b.inner);
  if (b is BasicType) {
    return b.kind == objectKind || a is BasicType && a.kind == b.kind;
  }
  if (a is InterfaceType && b is InterfaceType) return _isSubclass(a, b);
  if (a is BoundType) return b is BoundType && a.index == b.index;
  if (a is RecordType) {
    if (b is InterfaceType) return b.number == recordNumber();
    return b is RecordType &&
        _haveSameShape(a, b) &&
        _areSubtypes(a.fields, b.fields);
  }
  if (a is GenericType) {
    if (b is GenericType) {
      return areSameTypes(a.bounds, b.bounds) && isSubtype(a.inner, b.inner);
    }
    return b is InterfaceType && b.number == functionNumber();
  }
  if (a is FunctionType) {
    if (b is FunctionType) return _isSubfunction(a, b);
    return b is InterfaceType && b.number == functionNumber();
  }
  return false;
}

bool _isSubclass(InterfaceType a, InterfaceType b) {
  if (a.number == b.number) return _areSubtypes(a.arguments, b.arguments);
  final row = findSupertype(a.number, b.number);
  if (row == 0) return false;
  var wanted = b.arguments;
  if (wanted == null) return true;
  var template = supertypeArguments(row);
  while (template != null && wanted != null) {
    final RuntimeType expected;
    if (wanted case TypeList(:final head, :final tail)) {
      expected = head;
      wanted = tail;
    } else {
      expected = _terminal(wanted);
      wanted = null;
    }
    final RuntimeType actual;
    if (template case TypeList(:final head, :final tail)) {
      actual = head;
      template = tail;
    } else {
      actual = _terminal(template);
      template = null;
    }
    if (!_isTop(expected) &&
        !isSubtype(_substitute(actual, a.arguments, -1), expected)) {
      return false;
    }
  }
  return true;
}

bool _haveSameShape(RecordType a, RecordType b) {
  if (!isSame(a.names, b.names)) return false;
  var left = a.fields, right = b.fields;
  while (left is TypeList && right is TypeList) {
    left = left.tail;
    right = right.tail;
  }
  if (left == null) return right == null;
  return right != null && left is! TypeList && right is! TypeList;
}

bool _areSubtypes(TypeArguments? a, TypeArguments? b) {
  while (a is TypeList && b is TypeList) {
    if (!isSubtype(a.head, b.head)) return false;
    a = a.tail;
    b = b.tail;
  }
  return a == null || b == null || isSubtype(_firstType(a), _firstType(b));
}

/// A nonempty sequence that is not a TypeList is its last type.
RuntimeType _terminal(TypeArguments types) => unsafeCast<RuntimeType>(types);

RuntimeType _firstType(TypeArguments types) => switch (types) {
  TypeList(:final head) => head,
  _ => _terminal(types),
};

TypeArguments? _restTypes(TypeArguments types) => switch (types) {
  TypeList(:final tail) => tail,
  _ => null,
};

int _typeCount(TypeArguments? types) {
  var count = 0;
  while (types is TypeList) {
    count++;
    types = types.tail;
  }
  return types == null ? count : count + 1;
}

bool _isSubfunction(FunctionType a, FunctionType b) {
  if (!isSubtype(a.result, b.result)) return false;
  final source = a.shape, target = b.shape;
  var from = a.parameters, to = b.parameters;
  if (isSame(source, target)) return _areSubtypes(to, from);
  if (source.required > target.required ||
      source.positional < target.positional) {
    return false;
  }
  for (var i = 0; i < target.positional; i++) {
    final RuntimeType sourceType, targetType;
    if (from! case TypeList(:final head, :final tail)) {
      sourceType = head;
      from = tail;
    } else {
      sourceType = _terminal(from);
      from = null;
    }
    if (to! case TypeList(:final head, :final tail)) {
      targetType = head;
      to = tail;
    } else {
      targetType = _terminal(to);
      to = null;
    }
    if (!isSubtype(targetType, sourceType)) return false;
  }
  // A shape with named parameters has no extra optional positional parameters.
  var wanted = target.names;
  for (var p = source.names; p != null; p = p.tail) {
    if (wanted != null && isSame(p.name, wanted.name)) {
      if (p.isRequired && !wanted.isRequired) return false;
      final RuntimeType sourceType, targetType;
      if (to! case TypeList(:final head, :final tail)) {
        targetType = head;
        to = tail;
      } else {
        targetType = _terminal(to);
        to = null;
      }
      if (from! case TypeList(:final head, :final tail)) {
        sourceType = head;
        from = tail;
      } else {
        sourceType = _terminal(from);
        from = null;
      }
      if (!isSubtype(targetType, sourceType)) return false;
      wanted = wanted.tail;
    } else if (p.isRequired) {
      return false;
    } else {
      from = _restTypes(from!);
    }
  }
  return wanted == null;
}

/// The signature of [function] after it takes its type arguments.
RuntimeType instantiatedFunctionType(Object function, TypeArguments arguments) {
  final generic = typeOf(function) as GenericType;
  return _substitute(generic.inner, arguments, 0);
}

TypeArguments? _substituteAll(
  TypeArguments? list,
  TypeArguments? own,
  int depth,
) => list == null ? null : _substituteArguments(list, own, depth);

TypeArguments _substituteArguments(
  TypeArguments list,
  TypeArguments? own,
  int depth,
) => switch (list) {
  TypeList(:final head, :final tail) => TypeList(
    _substitute(head, own, depth),
    _substituteArguments(tail, own, depth),
  ),
  _ => _substitute(_terminal(list), own, depth),
};

/// Replaces class parameters when [depth] is negative, or function parameters
/// outside [depth] nested binders otherwise.
RuntimeType _substitute(RuntimeType type, TypeArguments? own, int depth) {
  if (type is VariableType && depth < 0) return _argument(own, type.index);
  if (type is BoundType && depth >= 0 && type.index >= depth) {
    return _argument(own, type.index - depth);
  }
  if (type is NullableType) {
    return nullable(_substitute(type.inner, own, depth));
  }
  if (type is InterfaceType) {
    return InterfaceType(
      type.number,
      _substituteAll(type.arguments, own, depth),
    );
  }
  if (type is FutureOrType) {
    return futureOr(_substitute(type.inner, own, depth));
  }
  if (type is RecordType) {
    return RecordType(_substituteAll(type.fields, own, depth), type.names);
  }
  if (type is GenericType) {
    if (depth >= 0) depth += _typeCount(type.bounds);
    final inner = _substitute(type.inner, own, depth);
    final bounds = _substituteArguments(type.bounds, own, depth);
    return inner is FunctionType ? GenericType(bounds, inner) : type;
  }
  if (type is FunctionType) {
    return FunctionType(
      _substitute(type.result, own, depth),
      _substituteAll(type.parameters, own, depth),
      type.shape,
    );
  }
  return type;
}

RuntimeType _argument(TypeArguments? at, int index) {
  for (var i = index; i > 0; i--) {
    if (at is! TypeList) return const BasicType(dynamicKind);
    at = at.tail;
  }
  return at == null ? const BasicType(dynamicKind) : _firstType(at);
}

/// Whether [a] and [b] are the same type.
bool isSameType(RuntimeType a, RuntimeType b) {
  if (isSame(a, b)) return true;
  if (a is BasicType) return b is BasicType && a.kind == b.kind;
  if (a is NullableType) {
    return b is NullableType && isSameType(a.inner, b.inner);
  }
  if (a is InterfaceType) {
    return b is InterfaceType &&
        a.number == b.number &&
        areSameTypes(a.arguments, b.arguments);
  }
  if (a is BoundType) return b is BoundType && a.index == b.index;
  if (a is FutureOrType) {
    return b is FutureOrType && isSameType(a.inner, b.inner);
  }
  if (a is RecordType) {
    return b is RecordType &&
        isSame(a.names, b.names) &&
        areSameTypes(a.fields, b.fields);
  }
  if (a is GenericType) {
    return b is GenericType &&
        areSameTypes(a.bounds, b.bounds) &&
        isSameType(a.inner, b.inner);
  }
  return a is FunctionType &&
      b is FunctionType &&
      _haveSameParameters(a.shape, b.shape) &&
      isSameType(a.result, b.result) &&
      areSameTypes(a.parameters, b.parameters);
}

/// Whether [a] and [b] take the same parameters. The order in which named ones
/// are declared, which their text keeps, does not matter.
bool _haveSameParameters(FunctionShape a, FunctionShape b) {
  if (isSame(a, b)) return true;
  if (a.required != b.required || a.positional != b.positional) return false;
  var left = a.names, right = b.names;
  while (left != null && right != null) {
    if (left.name != right.name || left.isRequired != right.isRequired) {
      return false;
    }
    left = left.tail;
    right = right.tail;
  }
  return left == null && right == null;
}

int _hashOfParameters(FunctionShape shape) {
  var hash = shape.required * 31 + shape.positional;
  for (var at = shape.names; at != null; at = at.tail) {
    hash = (hash * 7 + at.name.length + (at.isRequired ? 1 : 0)) & 0x3fffffff;
  }
  return hash;
}

/// Whether [a] and [b] are equal, one by one.
bool areSameTypes(TypeArguments? a, TypeArguments? b) {
  while (a is TypeList && b is TypeList) {
    if (!isSameType(a.head, b.head)) return false;
    a = a.tail;
    b = b.tail;
  }
  if (a == null || b == null) return a == b;
  return a is! TypeList &&
      b is! TypeList &&
      isSameType(_terminal(a), _terminal(b));
}

/// A number that is equal for equal types.
int hashOfType(RuntimeType type) {
  if (type is BasicType) return type.kind + 1;
  if (type is NullableType) return hashOfType(type.inner) * 7 + 1;
  if (type is InterfaceType) {
    return (hashOfTypes(type.arguments) * 31 + type.number) & 0x3fffffff;
  }
  if (type is BoundType) return type.index + 11;
  if (type is FutureOrType) return hashOfType(type.inner) * 19 + 5;
  if (type is RecordType) {
    return (hashOfTypes(type.fields) * 17 + type.names.length) & 0x3fffffff;
  }
  if (type is GenericType) {
    return (hashOfTypes(type.bounds) * 13 + hashOfType(type.inner)) &
        0x3fffffff;
  }
  if (type is! FunctionType) return 0;
  return (hashOfType(type.result) +
          hashOfTypes(type.parameters) * 5 +
          _hashOfParameters(type.shape)) &
      0x3fffffff;
}

/// A number that is equal for lists of equal types.
int hashOfTypes(TypeArguments? list) {
  var hash = 0;
  while (list is TypeList) {
    hash = (hash * 31 + hashOfType(list.head)) & 0x3fffffff;
    list = list.tail;
  }
  return list == null
      ? hash
      : (hash * 31 + hashOfType(_terminal(list))) & 0x3fffffff;
}

/// What the type of [object] is called.
String objectTypeName(Object? object) =>
    object == null ? 'Null' : typeName(typeOf(object));

/// What the class of [object] is called.
String objectClassName(Object object) {
  final type = typeOf(object);
  return type is InterfaceType ? className(type.number) : '';
}

/// How many type parameters functions around have, and those around them.
final class _Binders {
  final int count, before;
  final _Binders? outer;
  _Binders(this.count, this.before, this.outer);
}

/// What [type] is called.
String typeName(RuntimeType type) => _typeName(type, null);

String _typeName(RuntimeType type, _Binders? binders) {
  if (type is BasicType) return _basicName(type.kind);
  if (type is InterfaceType) {
    final name = className(type.number), arguments = type.arguments;
    return arguments == null ? name : '$name<${_listName(arguments, binders)}>';
  }
  if (type is NullableType) {
    final inner = type.inner, name = _typeName(inner, binders);
    final isPlain = inner is! FunctionType && inner is! GenericType;
    return isPlain ? '$name?' : '($name)?';
  }
  if (type is BoundType) return _boundName(type.index, binders);
  if (type is GenericType) return _genericName(type, binders);
  if (type is RecordType) return _recordName(type, binders);
  if (type is FutureOrType) {
    return 'FutureOr<${_typeName(type.inner, binders)}>';
  }
  return type is FunctionType ? _functionName(type, binders) : '';
}

String _boundName(int index, _Binders? binders) {
  var rest = index;
  for (var at = binders; at != null; at = at.outer) {
    if (rest < at.count) return 'Y${at.before + rest}';
    rest -= at.count;
  }
  return 'Y$rest';
}

String _genericName(GenericType type, _Binders? outer) {
  final before = outer == null ? 0 : outer.before + outer.count;
  final binders = _Binders(_typeCount(type.bounds), before, outer);
  var parameters = '', index = before;
  TypeArguments? at = type.bounds;
  while (at != null) {
    final RuntimeType argument;
    if (at case TypeList(:final head, :final tail)) {
      argument = head;
      at = tail;
    } else {
      argument = _terminal(at);
      at = null;
    }
    final bound = _typeName(argument, binders);
    final isTop = bound == 'Object?' || bound == 'dynamic';
    final comma = index == before ? '' : ', ';
    parameters = '$parameters${comma}Y$index${isTop ? '' : ' extends $bound'}';
    index++;
  }
  return '<$parameters>${_functionName(type.inner, binders)}';
}

String _basicName(int kind) {
  if (kind == dynamicKind) return 'dynamic';
  if (kind == voidKind) return 'void';
  if (kind == anyKind) return 'Object?';
  if (kind == objectKind) return 'Object';
  return kind == nullKind ? 'Null' : 'Never';
}

String _listName(TypeArguments types, _Binders? binders) {
  var name = _typeName(_firstType(types), binders);
  while (types is TypeList) {
    types = types.tail;
    name = '$name, ${_typeName(_firstType(types), binders)}';
  }
  return name;
}

String _recordName(RecordType type, _Binders? binders) {
  final first = _typeCount(type.fields) - type.names.length;
  var text = '', index = 0;
  var at = type.fields;
  while (at != null) {
    final RuntimeType argument;
    if (at case TypeList(:final head, :final tail)) {
      argument = head;
      at = tail;
    } else {
      argument = _terminal(at);
      at = null;
    }
    if (index > 0) text = '$text, ';
    if (index == first) text = '$text{';
    text = '$text${_typeName(argument, binders)}';
    if (index >= first) text = '$text ${type.names[index - first]}';
    index++;
  }
  return type.names.isEmpty ? '($text)' : '($text})';
}

String _functionName(FunctionType type, _Binders? binders) {
  var at = type.parameters;
  final result = _typeName(type.result, binders);
  if (at == null) return '() => $result';
  final shape = type.shape,
      prefixes = shape.prefixes,
      firstNamed = shape.positional;
  final text = StringBuffer();
  var parameter = shape.names;
  final named = parameter == null
      ? const <String>[]
      : List<String>.filled(prefixes.length - firstNamed - 1, '');
  for (var i = 0; at != null; i++) {
    final RuntimeType argument;
    if (at case TypeList(:final head, :final tail)) {
      argument = head;
      at = tail;
    } else {
      argument = _terminal(at);
      at = null;
    }
    final name = _typeName(argument, binders);
    if (i < firstNamed) {
      text.write(prefixes[i]);
      text.write(name);
    } else {
      named[parameter!.position - firstNamed] = name;
      parameter = parameter.tail;
    }
  }
  for (var i = 0; i < named.length; i++) {
    text.write(prefixes[firstNamed + i]);
    text.write(named[i]);
  }
  text.write(prefixes.last);
  text.write(result);
  return text.toString();
}
