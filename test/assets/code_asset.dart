import 'dart:ffi';

int call(DynamicLibrary library) {
  final abs = library.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'abs',
  );
  return abs(-42);
}

void main(List<String> args) {
  final first = DynamicLibrary.codeAsset(args.single);
  print(call(first));
  final second = DynamicLibrary.codeAsset(args.single);
  print(first == second);
  first.close();
  print(call(second));
  second.close();
}
