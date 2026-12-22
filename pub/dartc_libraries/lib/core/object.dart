part of 'core.dart';

/// Marks an argument that the caller left out.
const Object _absent = _Absent();

final class _Absent {
  const _Absent();
}

class Object {
  external const Object();
  external bool operator ==(Object other);
  external int get hashCode;
  external String toString();
  external dynamic noSuchMethod(Invocation invocation);
  external Type get runtimeType;
  external static int hash(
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
  ]);
  external static int hashAll(Iterable<Object?> objects);
  external static int hashAllUnordered(Iterable<Object?> objects);
}
