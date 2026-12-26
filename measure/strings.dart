// Word frequency: split, map updates, sort, string building.
import 'dart:io';

void main(List<String> args) {
  final text = File(args[0]).readAsStringSync();
  var check = 0;
  for (var round = 0; round < int.parse(args[1]); round++) {
    final counts = <String, int>{};
    for (final line in text.split('\n')) {
      for (final word in line.split(' ')) {
        if (word.isEmpty) continue;
        final key = word.toLowerCase();
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    final out = StringBuffer();
    for (final e in entries.take(1000)) {
      out.writeln('${e.key}: ${e.value}');
    }
    check += out.length + entries.length;
  }
  print(check);
}
