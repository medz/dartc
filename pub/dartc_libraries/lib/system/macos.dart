part of 'system.dart';

// The functions of libSystem. Addresses are integers, because the memory
// behind them may belong to the collector.

@Native<Pointer<Void> Function()>(symbol: '__error', isLeaf: true)
external Pointer<Void> _errorLocation();

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'nanosleep')
external int _nanosleep(int time, int left);

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'getcwd')
external int _getcwd(int buffer, int size);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'getentropy')
external int _getentropy(int buffer, int size);

@Native<IntPtr Function()>(symbol: '_NSGetEnviron')
external int _environmentLocation();

@Native<Int Function(IntPtr, Int, VarArgs<(Int,)>)>(symbol: 'open')
external int _open(int path, int flags, int mode);

@Native<Int Function(Int)>(symbol: 'close')
external int _close(int file);

@Native<IntPtr Function(Int, IntPtr, IntPtr)>(symbol: 'read')
external int _read(int file, int buffer, int count);

@Native<Void Function()>(symbol: 'tzset')
external void _tzset();

@Native<IntPtr Function(IntPtr, IntPtr)>(symbol: 'localtime_r')
external int _localtime(int time, int result);
