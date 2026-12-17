import 'dart:_heap/machine.dart'
    show addressOf, classNumber, isSame, objectHash;
import 'dart:_heap/numbers.dart' show sameObjects;
import 'dart:_heap/program.dart' show functionName, receiverOf, typesOf;
import 'dart:_heap/types.dart'
    show areSameTypes, hashOfTypes, objectClassName, objectTypeName;

@patch
bool identical(Object? a, Object? b) =>
    isSame(a, b) || (a is num || a is _Type) && _isSameValue(a, b);

/// Whether the number or type [a] is identical to [b], which is another
/// object: numbers with the same bits and equal types are.
bool _isSameValue(Object? a, Object? b) =>
    a is _Type ? a == b : sameObjects(a, b);

@patch
int _getHash(obj) => objectHash(addressOf(obj));

@patch
class Object {
  @patch
  bool operator ==(Object other) => isSame(this, other);

  @patch
  String toString() => _toString(this);

  @patch
  static String _toString(obj) {
    if (obj is _GrowableList) {
      return "Instance(length:${obj.length}) of 'List'";
    }
    if (obj is _List) return '_List len:${obj.length}';
    if (obj is _ImmutableList) return '_ImmutableList len:${obj.length}';
    if (obj is LinkedHashMap) return '_Map len:${obj.length}';
    if (obj is Type) return obj.toString();
    // The official runtime names it so, as it has no class of Dart.
    if (objectTypeName(obj) == '_TransferableTypedDataImpl') {
      return 'TransferableTypedData';
    }
    if (obj is Function) {
      return 'Closure: ${objectTypeName(obj)}${functionName(obj)}';
    }
    return "Instance of '${objectTypeName(obj)}'";
  }
}

@patch
@pragma('dartc:role', 'closure')
class _Closure {
  @patch
  bool operator ==(Object other) {
    if (isSame(this, other)) return true;
    final receiver = receiverOf(this), types = typesOf(this);
    if (other is! _Closure || classNumber(this) != classNumber(other)) {
      return false;
    }
    final otherReceiver = receiverOf(other);
    // The function that is given types can be a tear-off itself.
    return (types == null
            ? sameObjects(receiver, otherReceiver)
            : receiver == otherReceiver) &&
        areSameTypes(types, typesOf(other));
  }

  @patch
  int get hashCode {
    final receiver = receiverOf(this);
    final types = typesOf(this);
    if (types == null) return identityHashCode(receiver) + classNumber(this);
    return receiver.hashCode + classNumber(this) + hashOfTypes(types);
  }
}

@patch
@pragma('dartc:role', 'enumeration')
abstract class _Enum {
  @patch
  String _enumToString() => '${objectClassName(this)}.$_name';
}
