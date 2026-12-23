// Neither a choice between lists of different types nor a nested function
// knows how the list it holds is laid out.
void main(List<String> args) {
  final xs = <int>[1];
  final ys = args.isEmpty ? xs : <String>['x'];
  xs.add(2);
  print(ys.length);

  final fixed = const <int>[1];
  int length() => fixed.length;
  print(length());
}
