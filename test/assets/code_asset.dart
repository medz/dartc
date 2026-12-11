import 'dart:ffi';

void main() {
  final c = DynamicLibrary.codeAsset('c');
  print(c.providesSymbol('malloc'));
  // Closing what the process supplies unloads nothing.
  c.close();
  print(DynamicLibrary.codeAsset('c').providesSymbol('malloc'));
}
