part of 'core.dart';

// The compiler builds each call by the values it is given, this one too.
bool identical(Object? a, Object? b) => identical(a, b);

int identityHashCode(Object? object) => switch (object) {
  null || num() || String() || bool() || Record() => object.hashCode,
  _ => identityHash(object),
};
