/// Counts the passes of `for (var i = start; i < end; i++)` through a
/// recurrence that no closed form replaces.
void main(List<String> arguments) {
  final start = int.parse(arguments[0]), end = int.parse(arguments[1]);
  var x = 1;
  for (var i = start; i < end; i++) {
    x = (x * 5 + 1) % 1000003;
  }
  print(x);
}
