import 'dart:typed_data';

/// Loops that take several elements a trip and several threads at once.
void flip(Uint32List to, Uint32List from) {
  for (var i = 0; i < to.length; i++) {
    to[i] = from[i] ^ 5;
  }
}

int total(Uint32List from) {
  var sum = 7;
  for (var i = 0; i < from.length; i++) {
    sum += from[i];
  }
  return sum;
}

int marked(Uint8List from) {
  var count = 0;
  for (var i = 0; i < from.length; i++) {
    if (from[i] > 200) count++;
  }
  return count;
}

void blend(Float64List to, Float64List from, double part) {
  for (var i = 0; i < to.length; i++) {
    to[i] = to[i] + from[i] * part;
  }
}

/// Reads the lists in an order that no loop over elements can take.
int wrong(Uint32List list, int Function(int) element) {
  var count = 0;
  for (var i = list.length - 1; i >= 0; i--) {
    if (list[i] != element(i)) count++;
  }
  return count;
}

Uint32List counted(int n) {
  final list = Uint32List(n);
  for (var i = 0; i < n; i++) {
    list[i] = i;
  }
  return list;
}

void main(List<String> args) {
  final n = int.parse(args[1]), from = counted(n);
  switch (args.first) {
    case 'other':
      final to = Uint32List(n);
      flip(to, from);
      print((wrong(to, (i) => i ^ 5), wrong(from, (i) => i)));
    case 'same':
      flip(Uint32List.sublistView(from), from);
      print(wrong(from, (i) => i ^ 5));
    case 'half':
      final half = n ~/ 2;
      flip(.sublistView(from, half), .sublistView(from, 0, half));
      print(wrong(from, (i) => i < half ? i : i - half ^ 5));
    case 'next':
      // Each trip reads what the last one wrote.
      flip(.sublistView(from, 1), from);
      print(wrong(from, (i) => i.isOdd ? 5 : 0));
    case 'short':
      final to = Uint32List(n + 9);
      try {
        flip(to, from);
      } on RangeError {
        print(wrong(to, (i) => i < n ? i ^ 5 : 0));
      }
    case 'total':
      print(total(from) == 7 + n * (n - 1) ~/ 2);
    case 'marked':
      final bytes = Uint8List(8 * n);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = i;
      }
      // 201 to 255 of each 256.
      print(marked(bytes) * 256 == bytes.length * 55);
    case 'doubles':
      final to = Float64List(n), other = Float64List(n);
      for (var i = 0; i < n; i++) {
        to[i] = 1;
        other[i] = i.toDouble();
      }
      blend(to, other, 0.5);
      var count = 0;
      for (var i = n - 1; i >= 0; i--) {
        if (to[i] != 1 + i / 2) count++;
      }
      print(count);
  }
}
