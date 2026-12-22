// official: Dart 3.14.0 gives dynamic from an open context (pkg/analyzer/lib/src/dart/resolver/body_inference_context.dart).

/// A literal whose returned type is no subtype of its context has [the greatest
/// closure of the context](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L356-L363)
/// as its return type, here `Iterable<Object?>`.
void main() {
  final Iterable<dynamic> nested = [
    [1],
    [2, 3],
  ];
  show(nested.expand((x) => x));
}

void show<T>(Iterable<T> all) => print('${T == dynamic} $all');
