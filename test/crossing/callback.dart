// The same body called from C can run with the SSA command alone.
import 'ownership.dart' show respond;

void main(List<String> args) {
  print(respond(args.length + 11));
}
