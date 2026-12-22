// The message is evaluated only for a false condition, and nothing of an
// assertion is evaluated when assertions are not enabled.
int calls = 0;
bool holds(int n) {
  calls++;
  return n == 0;
}

class Even(final int n) {
  this : assert(n.isEven, 'odd ${++calls}');
}

void main(List<String> arguments) {
  assert(holds(0), 'unused ${calls = 100}');
  print(calls);
  assert(holds(arguments.length), 'message ${++calls}');
  print(Even(calls * 2).n);
}
