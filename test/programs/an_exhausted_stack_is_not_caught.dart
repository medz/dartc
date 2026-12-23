// official: Dart 3.14.0 throws an error that the exhausted isolate catches (#424).

import 'dart:isolate';

/// An isolate that exhausts its stack has [an error that cannot be effectively
/// caught](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12672-L12679)
/// and is suspended.
int depth(int n) => n == 0 ? 0 : 1 + depth(n - 1) * (n.isEven ? 1 : 3);

Future<void> main(List<String> args) async {
  final n = 1000000000 + args.length;
  try {
    final result = await Isolate.run(() {
      try {
        return '${depth(n)}';
      } on StackOverflowError {
        return 'caught';
      } finally {
        print('finally');
      }
    });
    print(result);
  } on RemoteError {
    print('The isolate ended.');
  }
}
