// SSA alone cannot build all of this program. What it built for the list
// must not join the rest.

void main() {
  final list = <String>['a'];
  list.add('b');
  print(list.map((text) => '$text!').join());
}
