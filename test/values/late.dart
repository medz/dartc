// A late variable takes its value at the first read, or from the program
// before that. A final one takes a single value.
int calls = 0;
int step(int n) {
  calls++;
  return n;
}

class Node(final int value) {}

class Box(int seed) {
  late int count;
  late final Node node = Node(step(seed) + this.seed);
  late final String text;
  late String? maybe = calls > 2 ? 'many' : null;
  late double ratio = seed / 2;
  int seed = seed;
}

class Self {
  late Self me = this;
  late int depth = me == this ? 1 : 2;
  late (int, String) pair = (depth, 'p');
}

late int recursive = step(1) == 1 && calls < 100 ? 11 : recursive;
int i = 0;
late final int twice = i++ == 0 ? twice + 1 : 0;
late final int single;
late num? any;
void readSingle() {
  print(single);
}

void writeSingle() {
  single = 4;
}

void readTwice() {
  print(twice);
}

void readAny() {
  print("$any");
}

int sum(int n) {
  late int total = step(n);
  late final int other = total + step(1);
  if (n.isEven) total = 5;
  var result = 0;
  for (var i = 0; i < 3; i++) {
    late int square = step(i) * i;
    if (i > 0) result += square + square;
  }
  return n > 1 ? result + other + total : result + total;
}

void main(List<String> args) {
  final n = args.length;
  final box = Box(n + 1);
  print(calls);
  print('${box.node.value} ${box.node.value} $calls');
  box.count = 7;
  box.count += n;
  print(box.count);
  box.text = 'once';
  print(box.text);
  print(box.maybe);
  box.maybe = null;
  print(box.maybe);
  box.ratio *= 2;
  print(box.ratio);
  final self = Self();
  print('${self.depth} ${self.pair.$1}${self.pair.$2} ${self.me == self}');
  print(recursive);
  writeSingle();
  readSingle();
  print(i);
  any = null;
  readAny();
  any = n + 0.5;
  readAny();
  calls = 0;
  print('${sum(n)} ${sum(n + 1)} ${sum(4)} $calls');
  late String label;
  if (n == 0) {
    label = 'none';
  } else {
    label = 'some';
  }
  void show() {
    print(label);
  }

  show();
  final String later;
  if (n == 0) {
    later = 'a';
  } else {
    later = 'b';
  }
  print(later);
}
