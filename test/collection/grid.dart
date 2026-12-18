import 'dart:typed_data';

int free(int last, int cut) {
  final marks = Uint8List(last + 1);
  for (var i = 1; i <= last; i += 3) {
    marks[i] = 1;
  }
  for (var i = 0; i <= last; i += 5) {
    marks[i] = 1;
  }
  for (var i = 2; i <= last; i += 4) {
    marks[i] = 0;
  }
  var score = 0;
  for (var i = 0; i <= last; i++) {
    if (marks[i] != 0) continue;
    if (i <= cut) score += 10;
    score++;
  }
  return score;
}

void main() {
  print(free(-1, 0));
  print(free(16, 5));
  print(free(68, -1));
  print(free(218, 36));
  print(free(218, 240));
}
