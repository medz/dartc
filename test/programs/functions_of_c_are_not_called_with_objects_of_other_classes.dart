// A function of C that the program uses as an object can be what a call of a
// function value reaches, as far as the number of arguments tells. None of the
// arguments can have the types that it takes.

import 'dart:ffi';

typedef Compare = int Function(Pointer<Void>, Pointer<Void>);

final compare = DynamicLibrary.process()
    .lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>), Compare>(
      'memcmp',
    );

final class Pair extends Struct {
  @Int32()
  external int a;

  @Int32()
  external int b;
}

final take = Pointer<NativeFunction<Void Function(Pair, Pair)>>.fromAddress(1)
    .asFunction<void Function(Pair, Pair)>();

class Message {}

abstract class Unused {}

String outcome(Object? Function() run) {
  try {
    return '${run()}';
  } on TypeError {
    return 'TypeError';
  }
}

Future<void> main() async {
  print(compare is Function);
  print(take is Function);
  final last = await Stream.value(Message()).fold<Message?>(null, (_, m) => m);
  print(last is Message);
  final Unused? none = await Stream<Unused?>.value(null)
      .fold<Unused?>(null, (_, m) => m);
  print(none);
  for (final dynamic f in [compare, take]) {
    print(outcome(() => f(Message(), Message())));
    print(outcome(() => f(null, null)));
    print(outcome(() => f(1, 'a')));
  }
  final dynamic equal = compare;
  print(outcome(() => equal(nullptr, Message())));
}
