import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

final class Link(final int value, final Link? next);

/// Tells whether Linux writes what the heap holds of a crash, and not the rest
/// of what it reserves, which would take a minute.
Future<void> main() async {
  print(_isDumped(1 << 20));
  print(await Isolate.run(() => _isDumped(1 << 21)));
}

bool _isDumped(int count) {
  final before = _dumped();
  Link? links;
  for (var i = 0; i < count; i++) {
    links = Link(i, links);
  }
  final array = Int64List(count);
  for (var i = 0; i < count; i++) {
    array[i] = i;
  }
  // The links have at least three words each.
  final held = _dumped() - before, least = count * 32 >> 10;
  return before < 128 << 10 &&
      held >= least &&
      held < 16 * least &&
      links!.value == array.last;
}

/// The kilobytes of memory of no file that the kernel writes of a crash.
int _dumped() {
  var sum = 0, size = 0;
  for (final line in File('/proc/self/smaps').readAsLinesSync()) {
    final words = line.split(RegExp(' +'));
    if (words.first == 'Size:') size = int.parse(words[1]);
    if (words.first == 'VmFlags:' && !words.contains('dd')) sum += size;
  }
  return sum;
}
