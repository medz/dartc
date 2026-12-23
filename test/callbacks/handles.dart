import 'dart:ffi';
import 'dart:isolate';

final api = DynamicLibrary.open('./api');

final same = api
    .lookupFunction<Handle Function(Handle), Object? Function(Object?)>('same');
final isNull = api
    .lookupFunction<Bool Function(Handle), bool Function(Object?)>('is_null');
final giveError = api
    .lookupFunction<Handle Function(Handle), Object Function(Object)>(
      'give_error',
    );
final propagate = api
    .lookupFunction<
      Double Function(Int, Double, Handle),
      double Function(int, double, Object)
    >('propagate');

final class Item(final int id);

/// Makes the collector look at everything.
void collect() {
  Object? last;
  for (var i = 0; i < 40000; i++) {
    last = List<Object?>.filled(100, last is List ? null : last);
  }
}

void values() {
  final item = Item(3);
  print([
    for (final o in [item, 'é', 1 << 62, 0.5, true, null])
      identical(same(o), o) || same(o) == o,
  ]);
  print([isNull(null), isNull(0)]);
  final nothing = api.lookupFunction<Handle Function(), Object? Function()>(
    'null_handle',
  );
  print(nothing());
  final errors = api.lookupFunction<Int Function(Handle), int Function(Object)>(
    'errors',
  );
  print(errors(item));
}

Object? echo(Object? object) =>
    object is int ? throw FormatException('$object') : (object, 1);

int throwsInside() {
  try {
    propagate(5, 2, 'inside');
  } on String catch (e) {
    return e.length;
  }
  return 0;
}

void throwing() {
  try {
    giveError(StateError('given'));
  } on StateError catch (e) {
    print(e.message);
  }
  var before = 1, text = 'kept';
  try {
    before = 2;
    text += '!';
    collect();
    propagate(9, 1.5, Item(8));
  } on Item catch (e) {
    print([e.id, before, text]);
  }
  final callBack = api
      .lookupFunction<
        Handle Function(
          Pointer<NativeFunction<Handle Function(Handle)>>,
          Handle,
        ),
        Object? Function(
          Pointer<NativeFunction<Handle Function(Handle)>>,
          Object?,
        )
      >('call_back');
  final function = Pointer.fromFunction<Handle Function(Handle)>(echo);
  print([callBack(function, 'a'), callBack(function, 5)]);
  final around = api
      .lookupFunction<
        Double Function(
          Pointer<NativeFunction<Int Function()>>,
          Double,
          Double,
          Long,
          Long,
        ),
        double Function(
          Pointer<NativeFunction<Int Function()>>,
          double,
          double,
          int,
          int,
        )
      >('around');
  print(around(Pointer.fromFunction(throwsInside, 0), 1, 2, 3, 4));
}

final hold = api
    .lookupFunction<
      Void Function(Handle, Handle),
      void Function(Object, Object)
    >('hold');

final kept = Item(4);

@pragma('vm:never-inline')
void holdItem() => hold(Item(1), Item(2));

void finalizers() {
  final holds = api.lookupFunction<Bool Function(), bool Function()>('holds');
  final count = api.lookupFunction<Int Function(), int Function()>(
    'finalizations',
  );
  hold(kept, kept);
  collect();
  print([holds(), count()]);
  holdItem();
  collect();
  print([holds(), count()]);
}

Future<void> ports() async {
  final port = ReceivePort();
  final messages = port.asBroadcastStream();
  final post = api
      .lookupFunction<Bool Function(Int64, Handle), bool Function(int, Object)>(
        'post',
      );
  final again = api
      .lookupFunction<
        Handle Function(Handle, Handle),
        Object Function(Object, Object)
      >('port_again');
  print(again(port.sendPort, 'none') == port.sendPort);
  final id = port.sendPort.nativePort;
  print([
    post(id, [1, 'b']),
    post(id, port),
    await messages.first,
  ]);
  final next = messages.first;
  api.lookupFunction<Void Function(Int64), void Function(int)>(
    'post_elsewhere',
  )(id);
  print(await next);
  port.close();
  print(post(id, 'late'));
}

var calls = 0;
int called() => ++calls;

void lending() {
  final lend = api
      .lookupFunction<
        Int Function(Pointer<NativeFunction<Int Function()>>),
        int Function(Pointer<NativeFunction<Int Function()>>)
      >('lend');
  final function = Pointer.fromFunction<Int Function()>(called, 0);
  print([lend(function), lend(function), calls]);
}

Future<void> main() async {
  final start = api
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'start',
      );
  print(start(NativeApi.initializeApiDLData));
  values();
  throwing();
  finalizers();
  await ports();
  lending();
  print(
    await Isolate.run(() {
      final item = Item(6);
      return [identical(same(item), item), throwsInside()];
    }),
  );
}
