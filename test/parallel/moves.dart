import 'dart:typed_data';

/// Copies and fills numbers of bytes that only the arguments tell.
void main(List<String> args) {
  final n = args.length + 9, from = Uint32List(n), to = Uint32List(n);
  for (var i = 0; i < n; i++) {
    from[i] = 7;
  }
  for (var i = 0; i < n; i++) {
    to[i] = from[i];
  }
  to.setRange(1, n, from);
  final all = List.filled(n, 3, growable: true)..addAll(to);
  print('${all.length} ${all.last}'.substring(0, n - 5));
}
