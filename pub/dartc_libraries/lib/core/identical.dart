part of 'core.dart';

// The compiler builds each call by the values it is given, this one too.
bool identical(Object? a, Object? b) => identical(a, b);

int identityHashCode(Object? object) => switch (object) {
  null || num() || String() || bool() || Record() => object.hashCode,
  // A field holds only the bits of these, so that they are who they are.
  Float32x4() ||
  Int32x4() ||
  Float64x2() ||
  ForeignAddress() => object.hashCode,
  _ => identityHash(object),
};
