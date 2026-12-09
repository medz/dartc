import 'dart:developer';
import 'dart:io';

int deliberateSignal(int depth) {
  if (depth > 0) return 1 + deliberateSignal(depth - 1);
  return Process.killPid(pid, ProcessSignal.sigabrt) ? 1 : 0;
}

void deliberateError() => throw StateError('release smoke');

void main(List<String> args) {
  if (const bool.fromEnvironment('readTls')) {
    try {
      SecurityContext().usePrivateKeyBytes([]);
    } on ArgumentError {
      // Reaching TLS makes its code part of this image.
    }
  }
  print(NativeRuntime.buildId);
  if (args.isEmpty) return;
  if (args.first == 'error') deliberateError();
  if (args.first == 'signal') print(deliberateSignal(args.length));
}
