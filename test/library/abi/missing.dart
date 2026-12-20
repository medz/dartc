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
}
