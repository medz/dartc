part of 'core.dart';

typedef Comparator<T> = int Function(T a, T b);

/// Values with an order.
abstract interface class Comparable<T> {
  int compareTo(T other);

  static int compare(Comparable a, Comparable b) => a.compareTo(b);
}
