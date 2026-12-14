// Run both the weak key constructor and the callback body through SSA.
import 'observations.dart' show fresh;
import 'ownership.dart' show respond;

void main(List<String> args) {
  print(respond(fresh(args.length + 10).id));
}
