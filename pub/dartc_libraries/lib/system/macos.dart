part of 'system.dart';

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'nanosleep')
external int _nanosleep(int time, int left);
