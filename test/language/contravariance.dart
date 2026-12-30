// A type argument that is narrower than the static type says makes the
// parameters of functions narrower.
// ignore_for_file: unnecessary_type_check

class Box<T>(final int Function(T) read) {
  int Function(T) method() => read;
  int take(T value) => 1;
  List<int Function(T)> get list => [read];
  int Function(T) operator [](int i) => read;
  int Function(T) operator +(int i) => read;
  int Function(T) operator ~() => read;
}

class Factory<T>(final int Function(T) read) {
  int Function(T) call() => read;
}

extension on Box<num> {
  int calls() => read(3) + method()(3);
  int passes() => pass(read);
}

class Reader(final int Function(num) read) {
  int call(int Function(num) other) => other(2.5);
}

// The compiler knows it as another function that takes these arguments.
int anyNumber(num value) => 77;

int pass(int Function(num) read, {int Function(num)? other}) => read(2.5);
int passList(List<int Function(num)> all) => all.first(2.5);
int passGeneric<A, R extends int>(R Function(A) read, A value) => read(value);
Iterable<int Function(num)> each(Box<num> box) sync* {
  yield box.read;
}

void attempt(String name, Object? Function() run) {
  try {
    print('$name ${run()}');
  } on TypeError {
    print('$name refused');
  }
}

void main(List<String> arguments) {
  final Box<num> box = Box<int>((x) => x.bitLength);
  final Box<num>? optional = arguments.isEmpty ? box : null;
  final isFirst = arguments.isEmpty;
  final reader = Reader(anyNumber);

  attempt('call', () => box.read(3));
  attempt('call of an element', () => box[0](3));
  attempt('call of a result', () => box.method()(3));
  attempt('call after null', () => optional?.read(3));
  attempt('call in parentheses', () => (box.read)(3));
  attempt('call after a call', () {
    Box<num> Function() make(int _) =>
        () => box;
    return make(box.read(3))().read(3) + make(0)()[box.read(1)](3);
  });
  attempt('call of an operator', () => (box + 1)(3) + (~box)(3));
  final Factory<num> factory = Factory<int>((x) => x.bitLength);
  attempt('call of an object', () => factory()(3));
  attempt('object', () => pass(factory()));
  attempt('call without a receiver', () => box.calls());
  attempt('without a receiver', () => box.passes());
  attempt('call with a double', () => box.read(2.5));
  attempt('covariant', () {
    final take = box.take;
    return take(3);
  });

  attempt('argument', () => pass(box.read));
  attempt('named argument', () => pass(anyNumber, other: box.read));
  attempt('result', () => pass(box.method()));
  attempt('element', () => pass(box[0]));
  attempt('argument of an object', () => reader(box.read));
  attempt('constructor', () => Reader(box.read).read(2.5));
  attempt('list', () => passList(box.list));
  attempt('generic', () => passGeneric<num, int>(box.read, 2.5));
  attempt('yield', () => each(box).first(2.5));
  attempt('library', () => [1.5].map(box.read).toList());
  attempt('conditional', () => (isFirst ? box.read : anyNumber)(2.5));
  attempt('if null', () => (optional?.read ?? anyNumber)(2.5));
  attempt('pattern', () {
    final Box(:read) = box;
    return pass(read);
  });
  attempt('tear-off', () => pass(box.method.call()));
  attempt('type test', () {
    final method = box.method;
    return method is int Function(num) Function();
  });
}
