// Values of variables that nothing can tell from ones made at the first read,
// and others that the program can.

class Counts {
  int runs = 0;
  double sum = 0.5;
  List<int>? last;
  Counts? next;
  void add(int n) {
    runs++;
    sum += n;
    last = [n, ...?last];
  }
}

class Node<T>(final T value, [final Node<T>? next]);

final counts = Counts();
final chain = Node('a', Node('b'));
final names = <String, List<int>>{};
final seen = <Object>{};
final list = <Object?>[];
var replaced = Counts();
final marker = Object();

/// Nothing reads this, so nobody hears of it.
final unread = noted('unread', 1);

int made = 0;

T noted<T>(String name, T value) {
  print('$name after ${++made - 1}');
  return value;
}

class Numbered {
  final int number = ++made;
}

final numbered = Numbered();
final early = noted('early', Counts());

class Positive {
  final int value;
  Positive(int n) : value = 100 ~/ n;
}

const zero = 0;
final failing = Positive(zero);
final int length = deep(30);

int deep(int n) => n == 0 ? 0 : 1 + deep(n - 1);

class Holder {
  static final all = <Holder>[];
  static final first = Holder();
  final Counts own = Counts();
}

final copy = Counts()..last = names['none'];

void fill(int n) {
  for (var i = 0; i < n; i++) {
    counts.add(i);
    (names['${i % 7}'] ??= []).add(i);
    seen.add('s${i % 5}');
    list.add(i.isEven ? 'text $i' : [i]);
    Holder.all.add(Holder());
    counts.next = Counts()..add(i);
  }
}

/// Each of these is small, but together they make 67 million objects, which
/// only a read may do.
class Tree(final Tree? a, final Tree? b, final Tree? c, final Tree? d);

Tree tree0() => Tree(null, null, null, null);
Tree tree1() => Tree(tree0(), tree0(), tree0(), tree0());
Tree tree2() => Tree(tree1(), tree1(), tree1(), tree1());
Tree tree3() => Tree(tree2(), tree2(), tree2(), tree2());
Tree tree4() => Tree(tree3(), tree3(), tree3(), tree3());
Tree tree5() => Tree(tree4(), tree4(), tree4(), tree4());
Tree tree6() => Tree(tree5(), tree5(), tree5(), tree5());
Tree tree7() => Tree(tree6(), tree6(), tree6(), tree6());
Tree tree8() => Tree(tree7(), tree7(), tree7(), tree7());
Tree tree9() => Tree(tree8(), tree8(), tree8(), tree8());
Tree tree10() => Tree(tree9(), tree9(), tree9(), tree9());
Tree tree11() => Tree(tree10(), tree10(), tree10(), tree10());
Tree tree12() => Tree(tree11(), tree11(), tree11(), tree11());
Tree tree13() => Tree(tree12(), tree12(), tree12(), tree12());

final large = tree13();

int leaves(Tree? tree) =>
    tree == null ? 1 : leaves(tree.a) + leaves(tree.b) + leaves(tree.c);

void main(List<String> arguments) {
  print('start $made');
  fill(200);
  print('${counts.runs} ${counts.sum} ${counts.last!.length}');
  print('${counts.next!.last} ${counts.next!.sum}');
  print('${names['3']!.length} ${seen.length} ${list[8]} ${list[199]}');
  print('${chain.value}${chain.next!.value} ${identical(marker, marker)}');
  replaced = Counts()..add(4);
  print(replaced.last);
  print(early.runs);
  print(numbered.number);
  for (var i = 0; i < 2; i++) {
    try {
      print(failing.value);
    } on UnsupportedError {
      print('divided by zero');
    }
  }
  print(
    '$length ${Holder.all.length} ${identical(Holder.first, Holder.first)}',
  );
  print(Holder.first.own.runs);
  print(copy.last);
  print('again ${counts.runs}');
  if (arguments.isNotEmpty) print(leaves(large));
}
