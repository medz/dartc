import 'dart:_heap/cold.dart' show coldActiveFrame;

@patch
int _awaitCallerPlace(int frame) {
  final active = coldActiveFrame();
  if (active != 0 && load64(frame) == load64(active + 24)) {
    return -load64(active + 16);
  }
  return load64(frame + 8) - codeStart();
}
