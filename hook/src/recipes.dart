import 'dart:convert';
import 'dart:typed_data';

/// Encodes the target names so readers can skip recipes for other systems.
Uint8List encodeRecipes(Map<String, Uint8List> recipes) {
  final bytes = BytesBuilder(copy: false);
  for (final MapEntry(:key, :value) in recipes.entries) {
    final name = ascii.encode(key);
    bytes
      ..addByte(name.length)
      ..add(name)
      ..add(
        (ByteData(4)..setUint32(0, value.length, .little)).buffer.asUint8List(),
      )
      ..add(value);
  }
  return bytes.takeBytes();
}

/// Each installation uses the host labels agreed on by the SDK and dartc.
Uint8List targetRecipe(Uint8List recipes, String target) {
  final data = ByteData.sublistView(recipes);
  var at = 0;
  while (at < recipes.length) {
    final size = recipes[at++];
    final name = ascii.decode(Uint8List.sublistView(recipes, at, at + size));
    at += size;
    final length = data.getUint32(at, .little);
    at += 4;
    if (name == target) return Uint8List.sublistView(recipes, at, at + length);
    at += length;
  }
  throw FormatException('Missing dartc installation data for $target.');
}
