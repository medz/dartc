/// Sums the first `trips` values of a list of `length`, newest first. Trips
/// past the end of the list change nothing.
final class _Node(final int value, final _Node? next);

void main(List<String> arguments) {
  final length = int.parse(arguments[0]), trips = int.parse(arguments[1]);
  _Node? head;
  for (var i = 1; i <= length; i++) {
    head = _Node(i, head);
  }
  var sum = 0;
  var node = head;
  for (var i = 0; i < trips; i++) {
    if (node != null) {
      sum += node.value;
      node = node.next;
    }
  }
  print(sum);
}
