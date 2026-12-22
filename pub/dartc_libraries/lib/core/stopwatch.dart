part of 'core.dart';

class Stopwatch {
  external Stopwatch();
  external int get frequency;
  external void start();
  external void stop();
  external void reset();
  external int get elapsedTicks;
  external Duration get elapsed;
  external int get elapsedMicroseconds;
  external int get elapsedMilliseconds;
  external bool get isRunning;
}
