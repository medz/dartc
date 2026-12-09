typedef Update = int Function(int by, {int scale});

int Function(int) counter(int seed) {
  var value = seed;
  return (int by) => value += by;
}

int immediate(int seed, int by) {
  var value = seed;
  return ((int increment) => value += increment)(by);
}

class Gauge {
  int value;
  Gauge(this.value);

  int add(int by, {int scale = 1}) => value += by * scale;
  int subtract(int by, {int scale = 2}) => value -= by * scale;
  int checked(int by, {int scale = 1}) {
    if (by < 0) throw by;
    return add(by, scale: scale);
  }
}

int invoke(Update update, int by) => update(by, scale: 2);
int trace = 0;
int mark(int n) {
  trace = trace * 10 + n;
  return n;
}

typedef Meter = Gauge;

void main(List<String> args) {
  final f = counter(7), alias = f, independent = counter(7);
  print(f(2)); // expect: 9
  print(alias(3)); // expect: 12
  print(independent(1)); // expect: 8
  print(immediate(7, 2)); // expect: 9
  final make = Gauge.new;
  print(identical(make, Meter.new)); // expect: true
  final a = make(10), b = Meter.new(10);
  final add = a.add;
  print(add == a.add); // expect: true
  print(add == b.add); // expect: false
  print(add == a.subtract); // expect: false
  final choice = args.length < 1 ? add : b.subtract;
  print(invoke(choice, 3)); // expect: 16
  print(choice(2)); // expect: 18
  print(add(scale: mark(1), mark(2))); // expect: 20
  print(Function.apply(add, [mark(3)], {#scale: mark(4)}) as int); // expect: 32
  print(trace); // expect: 1234
  try {
    invoke(a.checked, -7);
  } on int catch (value) {
    print(value);
  }
  // expect: -7
  try {
    Function.apply(add, [], {#unknown: mark(5)});
  } on NoSuchMethodError {
    print(trace);
  }
  // expect: 12345
  try {
    Function.apply(add, [true]);
  } on TypeError {
    print(a.value);
  }
  // expect: 32
}
