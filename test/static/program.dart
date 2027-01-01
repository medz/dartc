@DefaultAsset('library')
library;

import 'dart:ffi';
import 'dart:isolate';

@Native<Int Function(Int, Int)>(symbol: 'via_table')
external int viaTable(int operation, int x);
@Native<Int Function()>(symbol: 'via_pointer')
external int viaPointer();
@Native<Int Function(Int)>()
external int fill(int x);
@Native<Pointer<Uint8> Function(Int)>(symbol: 'name_of')
external Pointer<Uint8> nameOf(int x);
@Native<Int Function(Int, Int)>()
external int choose(int x, int y);
@Native<Int64 Function(Int64, Int64, Int64)>(symbol: 'divide_wide')
external int divideWide(int high, int low, int by);
@Native<Int Function()>(symbol: 'is_absent')
external int isAbsent();
@Native<Int Function(Int)>(symbol: 'keeps_errno')
external int keepsErrno(int wanted);
@Native<Int Function()>(symbol: 'real_path')
external int realPath();
@Native<Int Function()>(symbol: 'match_from')
external int matchFrom();
@Native<Int Function()>(symbol: 'wait_times_out')
external int waitTimesOut();
@Native<Void Function(Pointer<Uint8>)>()
external void tell(Pointer<Uint8> text);
@Native<Int Function()>(symbol: 'sees_environment')
external int seesEnvironment();
@Native<Double Function(Double, Double)>()
external double power(double x, double y);
@Native<Int Function(Pointer<NativeFunction<Int Function(Int)>>, Int)>(
  symbol: 'call_back',
)
external int callBack(Pointer<NativeFunction<Int Function(Int)>> f, int x);

@Native<Int Function()>(symbol: 'is_untouched')
external int isUntouched();

@Native<Int>()
external int counter;
@Native<Array<Int>>(symbol: 'shared_table')
@Array(4)
external Array<Int> sharedTable;

int _addTen(int x) => x + 10;

String _text(Pointer<Uint8> at) =>
    String.fromCharCodes([for (var i = 0; at[i] != 0; i++) at[i]]);

void main() async {
  print([for (var i = 0; i < 3; i++) viaTable(i, 7)]);
  print(viaPointer());
  print([fill(3), fill(4), counter]);
  counter = 50;
  sharedTable[3] = 1000;
  print([for (var i = 0; i < 8; i++) _text(nameOf(i))].join(' '));
  print([for (var i = 0; i < 8; i++) choose(i, 4)]);
  print(divideWide(3, 5, 7));
  print([isAbsent(), realPath(), matchFrom(), waitTimesOut()]);
  print([seesEnvironment(), power(2, 0.5)]);
  print(callBack(.fromFunction<Int Function(Int)>(_addTen, 0), 5));
  final kept = await Future.wait([
    for (var i = 1; i <= 4; i++)
      Isolate.run(() {
        for (var wanted = 0; wanted < 500; wanted++) {
          if (keepsErrno(i * 1000 + wanted) == 0) return false;
        }
        return true;
      }),
  ]);
  print([kept, isUntouched()]);
  tell(nameOf(6));
}
