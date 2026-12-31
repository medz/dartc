enum Side() {
  left,
  right,
}

/// Takes the hash codes of constant objects in a program that has no heap.
void main() {
  for (final side in Side.values) {
    print(side.hashCode == Side.left.hashCode);
  }
}
