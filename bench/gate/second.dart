// A second input of the size of medium.dart, over other parts of the
// libraries. tool/gate.dart asks it whether a rise in the build of that one is
// the compiler's or only that input's.
import 'dart:collection';
import 'dart:math';

class Order(final int id, final String customer, final List<double> lines)
    implements Comparable<Order> {
  double get total => lines.fold(0, (sum, line) => sum + line);

  @override
  int compareTo(Order other) => total.compareTo(other.total);
}

({double least, double most}) _range(Iterable<Order> orders) => (
  least: orders.map((o) => o.total).reduce(min),
  most: orders.map((o) => o.total).reduce(max),
);

void main() {
  final random = Random(7);
  final orders = List.generate(
    500,
    (i) => Order(i, 'c${random.nextInt(20)}', [
      for (var j = 0; j <= i % 4; j++) random.nextInt(1000) / 10,
    ]),
  );
  final byCustomer = SplayTreeMap<String, List<Order>>();
  final waiting = Queue<Order>.of(orders);
  while (waiting.isNotEmpty) {
    final order = waiting.removeFirst();
    (byCustomer[order.customer] ??= []).add(order);
  }
  for (final MapEntry(:key, :value) in byCustomer.entries) {
    value.sort();
    final (:least, :most) = _range(value);
    print('$key ${value.length} ${least.toStringAsFixed(1)} $most');
  }
}
