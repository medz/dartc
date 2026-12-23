// Library and static variables hold any type. One with an initializer that is
// no constant takes its value at the first read.
class Node(final int value, [var Node? next]) {
  static int made = 0;
  static Node root = Node(1);
  static final Node last = make(9);
  static Node make(int n) {
    made++;
    return Node(n);
  }

  static int get twice => made * 2;
  static set twice(int n) {
    made = n ~/ 2;
  }
}

int plain = 3;
double ratio = 1.5;
String name = 'start';
String? missing;
num any = 2;
num? maybe;
Object general = 'text';
Object? nothing;
bool flag = true;
bool? unknown;
Node node = Node(4, Node(5));
Node? head;
(int, String) pair = (1, 'one');
(Node, double) mixed = (Node(7), 2.5);
List<int> numbers = [1, 2, 3];
const Point origin = Point(0, 1);
Point place = const Point(2, 3);
class const Point(final int x, final int y);

enum Tone() {
  low,
  high,
}

Tone tone = Tone.high;
int trace = 0;
int step(int n) {
  trace = trace * 10 + n;
  return n;
}

final int first = step(1);
int second = step(2);
late int written;
late final int once;
late String text = 'lazy ${step(3)}';
int counter = plain + 1;
bool toggle = true;
int recursive = (toggle = !toggle) ? (recursive = 10) : recursive + 1;
double sum() {
  var s = 0.0;
  for (var i = 0; i < 5; i++) {
    ratio += 0.5;
    s += ratio;
  }
  return s;
}

void churn() {
  for (var i = 0; i < 300; i++) {
    head = Node(i, i % 7 == 0 ? null : head);
  }
}

void main(List<String> args) {
  final n = args.length;
  print(
    '$plain $ratio $name $missing $any $maybe $general $nothing $flag $unknown',
  );
  plain += n;
  name = '$name$n';
  missing = name;
  any = 2.5;
  maybe = 7;
  general = n;
  nothing = node;
  flag = !flag;
  unknown = flag;
  print(
    '$plain $name $missing $any $maybe $general ${nothing == node} $flag $unknown',
  );
  print(trace);
  print('${second + first} $trace ${first + second} $trace');
  second = 5;
  print('$second $trace');
  written = n;
  print(written);
  once = 8;
  print(once);
  print('$text $text $trace');
  churn();
  print(
    '${node.value} ${node.next!.value} ${head!.value} ${mixed.$1.value} ${mixed.$2} ${pair.$1}${pair.$2}',
  );
  pair = (n, 'x');
  mixed = (head!, 0.5);
  churn();
  print('${pair.$1}${pair.$2} ${mixed.$1.value} ${mixed.$2}');
  numbers.add(n);
  print('${numbers[0]} ${numbers.length}');
  numbers = [n];
  print(numbers.length);
  print('${origin.y} ${place.x}');
  place = Point(n, n);
  print(place.x);
  print(tone == Tone.high);
  tone = Tone.low;
  print(tone == Tone.high);
  print(
    '${Node.made} ${Node.root.value} ${Node.last.value} ${Node.made} ${Node.last.value} ${Node.twice}',
  );
  Node.twice = 8;
  Node.root = Node(n);
  churn();
  print('${Node.made} ${Node.root.value}');
  Node.made++;
  print(Node.made);
  print('$counter ${sum()} $ratio');
  print(recursive);
}
