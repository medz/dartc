import 'headers.dart';
import 'ids.dart';
import 'members.dart';
import 'subtypes.dart';

/// What the classes of a program tell of their types when it runs. What a class
/// has in the type arguments of those above it is no extension type there.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L1432-L1449)
final class RunTimeHierarchy(final Headers _headers, final Members _members)
    implements Hierarchy {
  @override
  ClassId get object => _headers.object;
  @override
  ClassId get future => _headers.future;
  @override
  ClassId get function => _headers.function;
  @override
  ClassId get record => _headers.record;

  @override
  TypeId supertypeOf(TypeId type, ClassId superclass) =>
      _members.erasedInside(_headers.supertypeOf(type, superclass));

  @override
  List<TypeId> supertypesOf(ClassId type) => [
    for (final above in _headers.supertypesOf(type))
      _members.erasedInside(above),
  ];

  @override
  int depthOf(ClassId type) => _headers.depthOf(type);

  @override
  bool isObject(TypeId type) => _headers.isObject(type);
}
