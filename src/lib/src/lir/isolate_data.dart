import 'dart:typed_data';

/// Isolated symbols get permanent offsets as their declarations arrive.
/// The template and the initial isolate share this layout.
final class IsolateData() {
  final offsets = <String, int>{};
  final references = <int, String>{};
  final _parts = BytesBuilder(copy: false);
  late final Uint8List bytes = _parts.takeBytes();

  void add(
    String name,
    Uint8List part, [
    Map<int, String> referring = const {},
  ]) {
    while (_parts.length % 16 != 0) {
      _parts.addByte(0);
    }
    offsets[name] = _parts.length;
    referring.forEach((at, target) => references[_parts.length + at] = target);
    _parts.add(part);
  }
}
