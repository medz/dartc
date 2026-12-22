import 'dart:io';

// The program ends with what it set, not with what main returns.
int main(List<String> args) {
  exitCode = args.length;
  return 7;
}
