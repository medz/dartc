// Members that dart:core declares for int, bool and String run from the
// libraries in pub/dartc_libraries.
void main() {
  print((-12).abs());
  print(12.compareTo(3));
  print(7.isNegative);
  print(true.hashCode == false.hashCode);
}
