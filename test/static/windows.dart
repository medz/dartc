@DefaultAsset('library')
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

@Native<Int Function(Int, Int)>(symbol: 'via_table')
external int viaTable(int operation, int x);
@Native<Int Function()>(symbol: 'via_pointer')
external int viaPointer();
@Native<Int Function(Int)>()
external int fill(int x);
@Native<Int Function()>(symbol: 'is_untouched')
external int isUntouched();
@Native<Pointer<Uint8> Function(Int)>(symbol: 'name_of')
external Pointer<Uint8> nameOf(int x);
@Native<Int Function(Int, Int)>()
external int choose(int x, int y);
@Native<Double Function(Double, Double)>()
external double power(double x, double y);
@Native<Int Function(Pointer<NativeFunction<Int Function(Int)>>, Int)>(
  symbol: 'call_back',
)
external int callBack(Pointer<NativeFunction<Int Function(Int)>> f, int x);
@Native<Int Function(Int)>(symbol: 'takes_much')
external int takesMuch(int x);
@Native<Int Function(Pointer<Uint8>)>(symbol: 'is_guarded')
external int isGuarded(Pointer<Uint8> text);
@Native<Int Function()>()
external int jumps();
@Native<Int Function()>()
external int fails();
@Native<Void Function(Pointer<Uint8>)>()
external void tell(Pointer<Uint8> text);
@Native<Int>()
external int counter;

int _addTen(int x) => x + 10;

String _text(Pointer<Uint8> at) =>
    String.fromCharCodes([for (var i = 0; at[i] != 0; i++) at[i]]);

void main(List<String> arguments) async {
  print([for (var i = 0; i < 3; i++) viaTable(i, 7)]);
  print([viaPointer(), fill(3), fill(4), counter]);
  print([for (var i = 0; i < 8; i++) _text(nameOf(i))].join(' '));
  print([for (var i = 0; i < 8; i++) choose(i, 4)]);
  print([power(2, 0.5), callBack(.fromFunction(_addTen, 0), 5)]);
  print([takesMuch(5), await Isolate.run(() => takesMuch(7))]);
  print([isGuarded(nameOf(3)), isUntouched(), fails()]);
  print(jumps());
  tell(nameOf(6));
  if (arguments.isNotEmpty) exit(3);
}
