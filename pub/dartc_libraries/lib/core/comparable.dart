part of 'core.dart';

typedef Comparator<T> = int Function(T a, T b);

abstract interface class Comparable<T> {
  int compareTo(T other);
  external static int compare(Comparable a, Comparable b);
}
