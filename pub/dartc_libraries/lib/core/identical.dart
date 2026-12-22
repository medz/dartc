part of 'core.dart';

external bool identical(Object? a, Object? b);

int identityHashCode(Object? object) => switch (object) {
  null || num() || String() || bool() || Record() => object.hashCode,
  _ => identityHash(object),
};
