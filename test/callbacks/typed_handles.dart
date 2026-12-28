import 'dart:ffi';
import 'dart:isolate';

final api = DynamicLibrary.open('./api');

final class Item(final int id);

final class Pair extends Struct {
  @Int32()
  external int a;
}

typedef Both = (int, {String name});
typedef Twice = int Function(int);

/// Makes the collector look at everything.
void collect() {
  Object? last;
  for (var i = 0; i < 40000; i++) {
    last = List<Object?>.filled(100, last is List ? null : last);
  }
}

int twice(int n) => 2 * n;

void simple() {
  print(
    api.lookupFunction<Handle Function(Handle), String Function(String)>(
      'same',
    )('text ${twice(4)}'),
  );
  print(
    api.lookupFunction<Handle Function(Handle), String? Function(String?)>(
      'same',
    )(null),
  );
  print(
    api.lookupFunction<Handle Function(Handle), int Function(int)>('same')(
          twice(1 << 61),
        ) +
        1,
  );
  print(
    api.lookupFunction<Handle Function(Handle), int? Function(int?)>('same')(7),
  );
  print(
    api.lookupFunction<Handle Function(Handle), double Function(double)>(
          'same',
        )(2.25) *
        2,
  );
  print(
    api.lookupFunction<Handle Function(Handle), bool Function(bool)>('same')(
      true,
    ),
  );
  print(
    api.lookupFunction<Handle Function(Handle), Null Function(Null)>('same')(
      null,
    ),
  );
}

void objects() {
  print(
    api
        .lookupFunction<Handle Function(Handle), Both Function(Both)>('same')((
          3,
          name: 'record',
        ))
        .name,
  );
  print(
    api
        .lookupFunction<Handle Function(Handle), List<int> Function(List<int>)>(
          'same',
        )([1, 2])
        .last,
  );
  print(
    api.lookupFunction<Handle Function(Handle), Twice Function(Twice)>('same')(
      twice,
    )(21),
  );
  final n = twice(5);
  print(
    api.lookupFunction<Handle Function(Handle), Twice? Function(Twice?)>(
      'same',
    )((m) => m + n)!(1),
  );
  print(
    api
        .lookupFunction<Handle Function(Handle), Item Function(Item)>('same')(
          Item(9),
        )
        .id,
  );
  print(
    api
        .lookupFunction<Handle Function(Handle), dynamic Function(dynamic)>(
          'same',
        )('dynamic')
        .length,
  );
  print(
    api
        .lookupFunction<
          Handle Function(Handle),
          Pointer<Int8> Function(Pointer<Int8>)
        >('same')(Pointer.fromAddress(16))
        .address,
  );
  print(
    api
        .lookupFunction<Handle Function(Handle), Pair Function(Pair)>('same')(
          Struct.create<Pair>()..a = 6,
        )
        .a,
  );
  print(
    api.lookupFunction<Bool Function(Handle), bool Function(String?)>(
      'is_null',
    )(null),
  );
  print(
    api
        .lookup<NativeFunction<Handle Function(Handle)>>('same')
        .asFunction<Symbol Function(Symbol)>()(#name),
  );
}

void wrong() {
  final same = api
      .lookupFunction<Handle Function(Handle), String Function(Object)>('same');
  try {
    print(same(twice(2)));
  } on TypeError {
    print('no String');
  }
  final number = api
      .lookupFunction<Handle Function(Handle), int Function(Object?)>('same');
  try {
    print(number(null));
  } on TypeError {
    print('no int');
  }
}

/// A call that throws before C gets anything keeps none of its arguments.
@pragma('vm:never-inline')
WeakReference<Item> refused() {
  final dynamic hold = api
      .lookupFunction<
        Void Function(Handle, Handle),
        void Function(Object, String)
      >('hold');
  final item = Item(twice(1));
  try {
    hold(item, twice(2));
  } on TypeError {
    return WeakReference(item);
  }
  throw StateError('C got a number as a String');
}

typedef Back = Handle Function(Handle);

String shout(String text) {
  collect();
  return '$text!';
}

int next(int n) => n + 1;
double half(double x) => x / 2;
bool? not(bool? b) => b == null ? null : !b;
Both rename(Both both) => (both.$1, name: 'new ${both.name}');

Item renumbered(Item item) {
  collect();
  return Item(item.id + 1);
}

Object? back(Pointer<NativeFunction<Back>> function, Object? object) {
  final callBack = api
      .lookupFunction<
        Handle Function(Pointer<NativeFunction<Back>>, Handle),
        Object? Function(Pointer<NativeFunction<Back>>, Object?)
      >('call_back');
  return callBack(function, object);
}

void called() {
  print(back(Pointer.fromFunction(shout), 'static'));
  print(back(Pointer.fromFunction(next), 1 << 62));
  print(back(Pointer.fromFunction(half), 0.5));
  print([
    back(Pointer.fromFunction(not), null),
    back(Pointer.fromFunction(not), true),
  ]);
  print(back(Pointer.fromFunction(rename), (1, name: 'a')));
  // Only the handles of C keep these.
  print((back(Pointer.fromFunction(renumbered), Item(twice(4))) as Item).id);
  print(back(Pointer.fromFunction(shout), 5) is TypeError);
}

void local() {
  final prefix = 'p${twice(1)}';
  final strings = NativeCallable<Back>.isolateLocal((String s) => '$prefix $s');
  final numbers = NativeCallable<Back>.isolateLocal(
    (int n) => n + prefix.length,
  );
  final doubles = NativeCallable<Back>.isolateLocal(
    (double x) => x * prefix.length,
  );
  final maybe = NativeCallable<Back>.isolateLocal((int? n) => (n, prefix));
  print([
    back(strings.nativeFunction, 'closure'),
    back(numbers.nativeFunction, 40),
    back(doubles.nativeFunction, 1.5),
    back(maybe.nativeFunction, null),
    back(maybe.nativeFunction, 3),
  ]);
  print(back(strings.nativeFunction, 4) is TypeError);
  print(back(numbers.nativeFunction, 'text') is TypeError);
  print(back(doubles.nativeFunction, null) is TypeError);
  for (final c in [strings, numbers, doubles, maybe]) {
    c.close();
  }
}

/// A function of C that nothing here calls.
@Native<Handle Function(Handle, Handle)>(symbol: 'nothing')
external String? nothing(String text, int? number);

Future<void> main(List<String> args) async {
  final start = api
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'start',
      );
  print(start(NativeApi.initializeApiDLData));
  if (args.isNotEmpty) print(nothing('text', null));
  simple();
  objects();
  wrong();
  final items = [for (var i = 0; i < 20; i++) refused()];
  collect();
  // The stack can still hold the last ones.
  print(items.where((item) => item.target != null).length < 10);
  called();
  local();
  final prefix = args.isEmpty ? 'in' : '';
  print(
    await Isolate.run(() {
      Object? function(String s) => '$prefix $s';
      final callable = NativeCallable<Back>.isolateLocal(function);
      final results = [
        back(callable.nativeFunction, 'isolate'),
        back(callable.nativeFunction, 1) is TypeError,
        back(Pointer.fromFunction(next), 1),
      ];
      callable.close();
      return results;
    }),
  );
}
