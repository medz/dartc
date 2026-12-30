// A type variable can have dynamic as its bound, or another variable that has.
// Its values have all members, and only the object tells which.
// [Property extraction](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15048-L15070)

class Box {
  int size = 1;
  final List<int> items = [1, 2];
  int Function(int) next = (n) => n + 1;
  int twice(int n) => n * 2;
  int operator [](int i) => items[i];
  void operator []=(int i, int value) => items[i] = value;
}

class Values<T extends dynamic> {
  void use(T value, T? other) {
    print(value.size);
    print(value.size = 7);
    print(value.size += 2);
    print(value.size++);
    print((value..size = 3).size);
    final twice = value.twice;
    print(twice(4));
    print(value.twice(5));
    print(value.next(6));
    print(value[1] += 5);
    print(other?.size);
    print(other?.size = 4);
    print(value.hashCode == value.hashCode);
    print(value.runtimeType == Box);
    fails(() => value.absent);
    fails(() => value.absent = 1);
    fails(() => value.size = 'text');
  }
}

class Inner<U extends dynamic, T extends U> {
  int use(T value) => (value.size += 1) as int;
}

int sizeOf<T extends dynamic>(T value) =>
    value is Box ? value.size : value.length as int;

void index<T extends dynamic>(T value) {
  fails(() => value[0]);
  fails(() => value[0] = 1);
}

void fails(void Function() use) {
  try {
    use();
    print('done');
  } on NoSuchMethodError {
    print('no such member');
  } on TypeError {
    print('another type');
  }
}

void main() {
  Values<Box>().use(Box(), null);
  Values<Box?>().use(Box(), Box());
  Values<dynamic>().use(Box(), Box());
  print(Inner<Object, Box>().use(Box()));
  print(sizeOf(Box()));
  print(sizeOf('four'));
  print(sizeOf<dynamic>([1, 2]));
  index(1);
  index(true);
  index((1, 2));
  index(null);
  index([2]);
}
