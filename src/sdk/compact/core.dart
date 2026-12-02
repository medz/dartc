import 'dart:_heap/cold.dart' show coldActiveFrame, coldFramePlace;

@patch
void _appendTraceFrames(List<int> returns, int frame, int start) {
  var active = coldActiveFrame();
  final maps = stackMaps();
  while (frame != 0) {
    final parent = load64(frame);
    if (active != 0 && parent == load64(active + 24)) {
      final entry = load64(active + 8);
      do {
        final place = coldFramePlace(active);
        if (place != 0) returns.add(-place);
        active = load64(active);
      } while (active != 0 && load64(active + 8) == entry);
      frame = entry;
      continue;
    }
    final at = load64(frame + 8) - start;
    if (findStackMap(maps, at) == 0) break;
    returns.add(at);
    frame = parent;
  }
}
