import 'dart:ffi';
import 'dart:io';

const image = 'counter';

@Native<Int32 Function(Int32)>(assetId: image, symbol: 'abs')
external int next(int argument);

@Native<Double Function(Double)>(assetId: 'global', symbol: 'sqrt')
external double root(double number);

@Native<Int32 Function()>(assetId: image)
external int missingCounterSymbol();

void main(List<String> args) {
  if (args.length == 2) {
    print(missingCounterSymbol());
    return;
  }
  // A known ID must not be loaded on a path that skips the call.
  if (args.length != 1) {
    print(root(9.0) == 3.0);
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
  final times = args.length + 1;
  for (var i = 0; i < times; i++) {
    final library = DynamicLibrary.codeAsset(image);
    final call = library
        .lookupFunction<Int32 Function(Int32), int Function(int)>('abs');
    print(call(-7));
    library.close();
  }
  print(next(-9));
  clock.reset();
  stderr.writeln(clock.elapsedTicks ~/ clock.frequency);
  try {
    final absent = DynamicLibrary.codeAsset('absent');
    absent.close();
  } on ArgumentError {
    print(1);
  }
}
