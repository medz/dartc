part of 'core.dart';

/// Marks an argument that the caller left out.
const Object _absent = _Absent();

final class _Absent {
  const _Absent();
}

class Object {
  const Object();

  bool operator ==(Object other) => identical(this, other);
  int get hashCode => identityHash(this);
  String toString() => instanceText(this);
  dynamic noSuchMethod(Invocation invocation) =>
      throw NoSuchMethodError.withInvocation(this, invocation);
  external Type get runtimeType;

  static int hash(
    Object? object1,
    Object? object2, [
    Object? object3 = _absent,
    Object? object4 = _absent,
    Object? object5 = _absent,
    Object? object6 = _absent,
    Object? object7 = _absent,
    Object? object8 = _absent,
    Object? object9 = _absent,
    Object? object10 = _absent,
    Object? object11 = _absent,
    Object? object12 = _absent,
    Object? object13 = _absent,
    Object? object14 = _absent,
    Object? object15 = _absent,
    Object? object16 = _absent,
    Object? object17 = _absent,
    Object? object18 = _absent,
    Object? object19 = _absent,
    Object? object20 = _absent,
  ]) {
    var state = _mix(_mix(_seed, object1), object2);
    if (identical(object3, _absent)) return state;
    state = _mix(state, object3);
    if (identical(object4, _absent)) return state;
    state = _mix(state, object4);
    if (identical(object5, _absent)) return state;
    state = _mix(state, object5);
    if (identical(object6, _absent)) return state;
    state = _mix(state, object6);
    if (identical(object7, _absent)) return state;
    state = _mix(state, object7);
    if (identical(object8, _absent)) return state;
    state = _mix(state, object8);
    if (identical(object9, _absent)) return state;
    state = _mix(state, object9);
    if (identical(object10, _absent)) return state;
    state = _mix(state, object10);
    if (identical(object11, _absent)) return state;
    state = _mix(state, object11);
    if (identical(object12, _absent)) return state;
    state = _mix(state, object12);
    if (identical(object13, _absent)) return state;
    state = _mix(state, object13);
    if (identical(object14, _absent)) return state;
    state = _mix(state, object14);
    if (identical(object15, _absent)) return state;
    state = _mix(state, object15);
    if (identical(object16, _absent)) return state;
    state = _mix(state, object16);
    if (identical(object17, _absent)) return state;
    state = _mix(state, object17);
    if (identical(object18, _absent)) return state;
    state = _mix(state, object18);
    if (identical(object19, _absent)) return state;
    state = _mix(state, object19);
    if (identical(object20, _absent)) return state;
    state = _mix(state, object20);
    return state;
  }

  static int hashAll(Iterable<Object?> objects) {
    var state = _seed;
    for (final object in objects) {
      state = _mix(state, object);
    }
    return state;
  }

  static int hashAllUnordered(Iterable<Object?> objects) {
    var sum = 0;
    var count = 0;
    for (final object in objects) {
      sum += _mix(_seed, object);
      count++;
    }
    return _mix(sum, count);
  }

  static const _seed = 0x243f6a8885a308d3;

  /// Every bit of [state] and of the hash of [object] changes about half of the
  /// low bits of the result.
  static int _mix(int state, Object? object) {
    final product = (state ^ object.hashCode) * 0x9e3779b97f4a7c15;
    return product ^ product >>> 32;
  }
}
