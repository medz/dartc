part of 'core.dart';

// The compiler builds each call by the values it is given, this one too.
bool identical(Object? a, Object? b) => identical(a, b);

/// Whether two objects are the same lanes or the same pointer, whose objects the
/// compiler makes where it needs one.
bool _areSameValue(Object a, Object b) =>
    a is ForeignAddress ? a.isSameAddress(b) : a == b;

int _addressIn(Object? object) => object is ForeignAddress ? object.address : 0;

int identityHashCode(Object? object) => switch (object) {
  null || num() || String() || bool() || Record() => object.hashCode,
  // A field holds only the bits of these, so that they are who they are.
  Float32x4() ||
  Int32x4() ||
  Float64x2() ||
  ForeignAddress() => object.hashCode,
  _ => identityHash(object),
};
