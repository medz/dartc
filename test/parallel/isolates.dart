import 'dart:isolate';

import 'loops.dart' show fold;

int both(int n) => fold(n, 37) + fold(n + 1, 53);

/// Asks for help again and again until no stack is left.
int deep(int n, int depth) =>
    (depth % 128 == 0 ? both(n) : depth) + deep(n, depth + 1) + 1;

Future<void> main(List<String> args) async {
  final n = int.parse(args.first);
  switch (args.skip(1).firstOrNull) {
    case null:
      print(both(await Isolate.run(() => n)));
    case 'many':
      print({
        ...await [for (var i = 0; i < 8; i++) Isolate.run(() => both(n))].wait,
        both(n),
      });
    case 'exhausted':
      try {
        await Isolate.run(() => deep(1000000, 0));
      } on RemoteError {
        print(both(n));
      }
  }
}
