import 'dart:ffi';
import 'dart:io';
import 'dart:math';

const image = 'counter';

@Native<Int32 Function(Int32)>(assetId: image, symbol: 'abs')
external int next(int argument);

// time_t is a signed 64-bit integer on the supported targets.
@Native<Double Function(Int64, Int64)>(assetId: 'global')
external double difftime(int end, int start);

@Native<Int32 Function()>(assetId: image)
external int missingCounterSymbol();

void main(List<String> args) {
  if (args.length == 2) {
    print(missingCounterSymbol());
    return;
  }
  // A known ID must not be loaded on a path that skips the call.
  if (args.length != 1) {
    print(sqrt(difftime(10, 1)) == 3.0);
    return;
  }
  late final clock = Stopwatch();
  clock.start();
  var result = 0;
  for (var i = 0; i < 2; i++) {
    result = next(result - 1);
  }
  clock.stop();
  print(result);
  // Two earlier opens are still live when the loop opens the next library.
  var first = DynamicLibrary.codeAsset(image);
  var second = DynamicLibrary.codeAsset(image);
  for (var i = 0; i < args.length + 4; i++) {
    final fresh = DynamicLibrary.codeAsset(image);
    final call = first.lookupFunction<Int32 Function(Int32), int Function(int)>(
      'abs',
    );
    print(call(-7));
    first.close();
    first = second;
    second = fresh;
  }
  first.close();
  second.close();
  print(next(-9));
  clock.reset();
  stderr.writeln(clock.elapsedTicks ~/ clock.frequency);
  try {
    DynamicLibrary.codeAsset('absent').close();
  } on ArgumentError {
    print(1);
  }
}
