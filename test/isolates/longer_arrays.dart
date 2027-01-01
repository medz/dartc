import 'dart:typed_data';

/// Has no object that outlives a call, so each array takes the place of the one
/// before. The later ones are longer, and it never ends by itself.
void main() {
  for (var i = 0; ; i++) {
    print(_sum(i == 0 ? 70003 : 170003));
  }
}

int _sum(int count) {
  final bytes = Uint8List(count);
  for (var i = 0; i < count; i += 3) {
    bytes[i] = i;
  }
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += bytes[i];
  }
  return sum;
}
