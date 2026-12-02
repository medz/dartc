// What types say about each other and about objects.
import 'machine.dart';
import 'program.dart';
import 'type_objects.dart';

/// Where classes are that have been found to be of others, or 0.
int _found = 0;
const _foundCount = 1024;

/// Whether [value] is of [type].
bool isInstance(Object? value, RuntimeType type) {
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

bool _isInstance(Object? value, RuntimeType type) {
  if (value == null) return isSubtype(const BasicType(nullKind), type);
  if (type is BasicType && type.kind <= objectKind) return true;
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
    InterfaceType(futureNumber(), TypeList(inner, null));

bool _areTop(TypeList? types) {
  for (var at = types; at != null; at = at.tail) {
    if (!_isTop(at.head)) return false;
  }
  return true;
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
  for (var at = superTypesOf(a.number); at != null; at = at.tail) {
    if (at.number == b.number) {
      var template = at.arguments, wanted = b.arguments;
      while (template != null && wanted != null) {
        if (!_isTop(wanted.head) &&
            !isSubtype(
              _substitute(template.head, a.arguments, -1),
              wanted.head,
            )) {
          return false;
        }
        template = template.tail;
        wanted = wanted.tail;
      }
      return true;
    }
  }
  return false;
}

bool _haveSameShape(RecordType a, RecordType b) {
  if (!isSame(a.names, b.names)) return false;
  var left = a.fields, right = b.fields;
  while (left != null && right != null) {
    left = left.tail;
    right = right.tail;
  }
  return left == null && right == null;
}

bool _areSubtypes(TypeList? a, TypeList? b) {
  while (a != null && b != null) {
    if (!isSubtype(a.head, b.head)) return false;
    a = a.tail;
    b = b.tail;
  }
  return true;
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
  for (var i = 0; i < source.positional; i++) {
    if (i < target.positional) {
      if (!isSubtype(to!.head, from!.head)) return false;
      to = to.tail;
    }
    from = from!.tail;
  }
  var wanted = target.names;
  for (var p = source.names; p != null; p = p.tail) {
    if (wanted != null && isSame(p.name, wanted.name)) {
      if (p.isRequired && !wanted.isRequired ||
          !isSubtype(to!.head, from!.head)) {
        return false;
      }
      wanted = wanted.tail;
      to = to.tail;
    } else if (p.isRequired) {
      return false;
    }
    from = from!.tail;
  }
  return wanted == null;
}

/// The signature of [function] after it takes its type arguments.
RuntimeType instantiatedFunctionType(Object function, TypeList arguments) {
  final generic = typeOf(function) as GenericType;
  return _substitute(generic.inner, arguments, 0);
}

TypeList? _substituteAll(TypeList? list, TypeList? own, int depth) =>
    list == null
    ? null
    : TypeList(
        _substitute(list.head, own, depth),
        _substituteAll(list.tail, own, depth),
      );

/// Replaces class parameters when [depth] is negative, or function parameters
/// outside [depth] nested binders otherwise.
RuntimeType _substitute(RuntimeType type, TypeList? own, int depth) {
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
    if (depth >= 0) {
      for (TypeList? at = type.bounds; at != null; at = at.tail) {
        depth++;
      }
    }
    final inner = _substitute(type.inner, own, depth);
    final bounds = _substituteAll(type.bounds, own, depth);
    return inner is FunctionType && bounds != null
        ? GenericType(bounds, inner)
        : type;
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

RuntimeType _argument(TypeList? at, int index) {
  for (var i = index; i > 0 && at != null; i--) {
    at = at.tail;
  }
  return at == null ? const BasicType(dynamicKind) : at.head;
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
bool areSameTypes(TypeList? a, TypeList? b) {
  while (a != null && b != null) {
    if (!isSameType(a.head, b.head)) return false;
    a = a.tail;
    b = b.tail;
  }
  return a == null && b == null;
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
int hashOfTypes(TypeList? list) {
  var hash = 0;
  for (var at = list; at != null; at = at.tail) {
    hash = (hash * 31 + hashOfType(at.head)) & 0x3fffffff;
  }
  return hash;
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
  var count = 0;
  for (TypeList? at = type.bounds; at != null; at = at.tail) {
    count++;
  }
  final before = outer == null ? 0 : outer.before + outer.count;
  final binders = _Binders(count, before, outer);
  var parameters = '', index = before;
  for (TypeList? at = type.bounds; at != null; at = at.tail) {
    final bound = _typeName(at.head, binders);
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

String _listName(TypeList list, _Binders? binders) {
  var name = _typeName(list.head, binders);
  for (var at = list.tail; at != null; at = at.tail) {
    name = '$name, ${_typeName(at.head, binders)}';
  }
  return name;
}

String _recordName(RecordType type, _Binders? binders) {
  var count = 0;
  for (var at = type.fields; at != null; at = at.tail) {
    count++;
  }
  final first = count - type.names.length;
  var text = '', index = 0;
  for (var at = type.fields; at != null; at = at.tail) {
    if (index > 0) text = '$text, ';
    if (index == first) text = '$text{';
    text = '$text${_typeName(at.head, binders)}';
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
  for (var i = 0; i < firstNamed; i++) {
    text.write(prefixes[i]);
    text.write(_typeName(at!.head, binders));
    at = at.tail;
  }
  if (shape.names != null) {
    final named = List<String>.filled(prefixes.length - firstNamed - 1, '');
    for (var p = shape.names; p != null; p = p.tail) {
      named[p.position - firstNamed] = _typeName(at!.head, binders);
      at = at.tail;
    }
    for (var i = 0; i < named.length; i++) {
      text.write(prefixes[firstNamed + i]);
      text.write(named[i]);
    }
  }
  text.write(prefixes.last);
  text.write(result);
  return text.toString();
}
