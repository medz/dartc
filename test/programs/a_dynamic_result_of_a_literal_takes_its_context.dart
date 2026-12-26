// official: Dart 3.14.0 gives dynamic from an open context (pkg/analyzer/lib/src/dart/resolver/body_inference_context.dart).

/// A literal whose returned type is no subtype of its context has [the greatest
/// closure of the context](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L356-L363)
/// as its return type, here `Iterable<Object?>`.
void main() {
  final Iterable<dynamic> nested = [
    [1],
    [2, 3],
  ];
  show(nested.expand((x) => x));
}

void show<T>(Iterable<T> all) => print('${T == dynamic} $all');
