import 'dart:ffi';

int call(DynamicLibrary library) {
  final abs = library.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'abs',
  );
  return abs(-42);
}

void main(List<String> args) {
  final id = args.single;
  final first = DynamicLibrary.codeAsset(id);
  print(call(first));
  useBoth(first, DynamicLibrary.codeAsset(args.single));
}

void useBoth(DynamicLibrary first, DynamicLibrary second) {
  print(first == second);
  first.close();
  print(call(second));
  second.close();
}
