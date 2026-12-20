final class Node {
  final Node? child;
  final int value;
  const Node(this.child, this.value);
}

const leaf = Node(null, 72);
const root = Node(leaf, 33);
int getValue(Node node) {
  final child = node.child;
  return child == null ? node.value : node.value + child.value;
}

void main(List<String> args) {
  print(getValue(args.length == 0 ? root : leaf));
}
