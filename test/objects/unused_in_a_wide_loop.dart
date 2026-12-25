import 'dart:typed_data';

/// Nothing reads what a trip computes of [b].
void ignoring(Uint32List out, Int32List b, int k) {
  for (var i = 0; i < out.length; i++) {
    // ignore: unused_local_variable
    final unused = (out[i] == b[i] ? b[i] : k) >> 12;
    out[i] = out[i] + k + 1;
  }
}

void plain(Uint32List out, Int32List b, int k) {
  for (var i = 0; i < out.length; i++) {
    final unused = b[i];
    out[i] = out[i] + k;
  }
}

void main() {
  final out = Uint32List(40), b = Int32List(40);
  ignoring(out, b, 3);
  plain(out, b, 2);
  print(out);
}
