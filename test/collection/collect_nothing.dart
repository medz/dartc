import '../support/no_collector.dart'
    if (dartc.library.collector) 'dartc:collector';

/// Asks for a collection in a program that has no heap.
void main() {
  collectNext();
  print(1);
}
