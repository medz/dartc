import 'dart:isolate';

/// No heap has room for this many elements.
Future<void> main() async {
  print(await Isolate.run(() => List.filled(1 << 40, 0).length));
}
