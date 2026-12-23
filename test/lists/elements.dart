// Elements of every representation survive growth and collection.

final class Node(final int value);

class Holder(final List<Node> nodes);

List<Node> build(int n) {
  final nodes = <Node>[];
  for (var i = 0; i < n; i++) {
    nodes.add(Node(i));
  }
  return nodes;
}

int sum(List<Node> nodes) {
  var total = 0;
  for (var i = 0; i < nodes.length; i++) {
    total += nodes[i].value;
  }
  return total;
}

void main(List<String> args) {
  final n = args.length + 1000;
  final holder = Holder(build(n));
  print(sum(holder.nodes));
  holder.nodes[0] = Node(1000000);
  build(n);
  print(sum(holder.nodes));

  final doubles = List<double>.filled(3, 1.5);
  doubles[1] = -0.0;
  print('${doubles[0]} ${doubles[1]}');

  final flags = <bool>[true, n == 1000];
  flags.add(false);
  print('${flags[0]} ${flags[1]} ${flags[2]}');

  final texts = <String>['a', 'b$n'];
  texts.add('水');
  print('${texts[0]}${texts[1]}${texts[2]} ${texts.length}');

  final mixed = <Object?>[1, 'two', null, 2.5, 4611686018427387904];
  mixed.add(true);
  for (var i = 0; i < mixed.length; i++) {
    print(mixed[i]);
  }

  final wide = List<Node?>.filled(n, null);
  wide[n - 1] = Node(3);
  print('${wide[0] == null} ${wide[n - 1]!.value}');

  final all = <Object>[...flags, ...doubles, ...texts]..addAll(<Object>['end']);
  print(all.join(' '));
}
