class Counter {
  int value;
  Counter(this.value);

  int apply(int x) => value + x;
}

class Offset extends Counter {
  Offset(int value) : super(value);

  @override
  int apply(int x) => super.apply(x) + 10;
}

class Missing {
  @override
  int noSuchMethod(Invocation call) {
    print(call.memberName == #adjust);
    print(call.isMethod);
    print(call.isAccessor);
    print(call.positionalArguments.length);
    print(call.namedArguments.length);
    print(call.typeArguments.length);
    return 10 * (call.positionalArguments[0] as int) +
        (call.namedArguments[#by] as int);
  }
}

int trace = 0;
int mark(int digit) {
  trace = trace * 10 + digit;
  return digit;
}

int throughBase(Counter receiver, int x) => receiver.apply(x);

void main(List<String> args) {
  final first = Counter(7);
  final second = Counter(7);
  final alias = first;
  print(identical(first, second)); // expect: false
  print(identical(alias, first)); // expect: true
  alias.value = 11;
  print(first.value); // expect: 11
  print(second.value); // expect: 7
  final other = Offset(7);
  print(other.apply(3)); // expect: 20
  final Counter selected = args.length < 1 ? first : other;
  print(throughBase(selected, 3)); // expect: 14
  print((mark(1) < 2 ? first : other).apply(mark(2))); // expect: 13
  final dynamic missing = Missing();
  print(missing.adjust(by: mark(3), mark(4)) as int);
  // expect: true
  // expect: true
  // expect: false
  // expect: 1
  // expect: 1
  // expect: 0
  // expect: 43
  print(trace); // expect: 1234
}
