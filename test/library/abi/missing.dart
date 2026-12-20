import 'dart:ffi';

void main(List<String> args) {
  try {
    final library = DynamicLibrary.open('./absent-library');
    library.close();
  } on ArgumentError {
    print(1);
  }
  final library = DynamicLibrary.process();
  try {
    final absent = library.lookupFunction<Int64 Function(), int Function()>(
      'absent_dartc_symbol',
    );
    print(absent());
  } on RangeError {
    print(0);
  } on ArgumentError {
    print(2);
  }
  library.close();
  try {
    print(int.parse(args[0]));
  } on ArgumentError {
    print(3);
  }

  // Both opens may return the same OS handle. An alias shares the first
  // object's lifetime. A second open remains usable after the first close.
  final first = DynamicLibrary.open('./fixture');
  final alias = first;
  final second = DynamicLibrary.open('./fixture');
  alias.close();
  try {
    final closed = first
        .lookupFunction<Pointer<Int64> Function(), Pointer<Int64> Function()>(
          'borrow',
        );
    print(closed()[0]);
  } on StateError {
    print(4);
  }
  final live = second
      .lookupFunction<Pointer<Int64> Function(), Pointer<Int64> Function()>(
        'borrow',
      );
  print(live()[2]);
  second.close();
}
