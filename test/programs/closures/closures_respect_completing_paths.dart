class Gauge {
  int value;

  Gauge(int seed, {required int bonus}) : value = 0 {
    value = (() => seed + bonus)();
  }
}

class Forwarded extends Gauge {
  Forwarded(super.seed, {required super.bonus});
}

class PrimaryGauge(int seed) {
  int value = 0;

  this {
    value = (() => seed + 1)();
  }
}

int guarded(int value) {
  try {
    return value < 0 ? throw 7 : value;
  } on int catch (error) {
    return error;
  }
}

bool accepts(int value) {
  try {
    return value < 0 ? throw 11 : true;
  } on int {
    return false;
  }
}

int Function() make(int value) {
  if (value < 0) return (throw 13);
  return value < 1 ? throw 17 : () => value;
}

int callFactory(int value) {
  try {
    final read = make(value);
    return read();
  } on int catch (error) {
    return error;
  }
}

int reached(int value) {
  if (value < 0) {
    return 23;
  } else {
    return value + 1;
  }
  late int dead = 29;
  final unreachable = () => dead;
}

int sumEight(int a, int b, int c, int d, int e, int f, int g, int h) =>
    a + b + c + d + e + f + g + h;

int guardedEight(int value) {
  try {
    return sumEight(value, 2, 3, 4, 5, 6, 7, 8);
  } on int {
    return -1;
  }
}

int take(int value, {int scale = 3}) => value * scale;
int named({required int value}) => value;

int invalidApply(bool extra) {
  try {
    final argument = PrimaryGauge(1);
    if (extra) {
      Function.apply(take, [argument, 1]);
    } else {
      Function.apply(take, [argument]);
    }
  } on NoSuchMethodError {
    return 31;
  } on TypeError {
    return 37;
  }
  return 0;
}

void main(List<String> args) {
  final value = args.length < 1 ? -1 : 2;
  print(Gauge(value, bonus: 2).value); // expect: 1
  print(Forwarded(value, bonus: 3).value); // expect: 2
  print(PrimaryGauge(value).value); // expect: 0
  print(guarded(value)); // expect: 7
  print(accepts(value)); // expect: false
  print(callFactory(value)); // expect: 13
  print(callFactory(0)); // expect: 17
  print(reached(value)); // expect: 23
  print(guardedEight(value)); // expect: 34
  print(Function.apply(take, (([value])), (null)) as int); // expect: -3
  print(
    Function.apply(named, (null), (({#value: value}))) as int,
  ); // expect: -1
  print(invalidApply(false)); // expect: 37
  print(invalidApply(true)); // expect: 31
}
