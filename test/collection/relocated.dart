// The reference inside a constant is relative to this particular load.
final class const Node(final Node? child, final int value);

const leaf = Node(null, 72);
const root = Node(leaf, 33);

int valueOf(Node node) {
  final child = node.child;
  return child == null ? node.value : node.value + child.value;
}

void main(List<String> args) {
  print(valueOf(args.length == 1 ? leaf : root));
}
