import '../support/no_collector.dart'
    if (dart.library.dartc.collector) 'dart:dartc.collector';

/// Asks for a collection in a program that has no heap.
void main() {
  collectNext();
  print(1);
}
