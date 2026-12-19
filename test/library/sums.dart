import 'steps.dart';

/// Runs the work of caller.c as a Dart command.
void main() {
  var total = 0;
  for (var n = 0; n < 2000; n++) {
    total += listSum(n);
  }
  print(total);
}
