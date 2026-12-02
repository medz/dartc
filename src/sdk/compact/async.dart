import 'dart:_heap/cold.dart' show coldActiveFrame, coldFramePlace;

@patch
int _awaitCallerPlace(int frame) {
  final active = coldActiveFrame();
  if (active != 0 && load64(frame) == load64(active + 24)) {
    return -coldFramePlace(active);
  }
  return load64(frame + 8) - codeStart();
}
