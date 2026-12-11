import 'dart:ffi';

void main() {
  print(DynamicLibrary.codeAsset('c').providesSymbol('malloc'));
}
