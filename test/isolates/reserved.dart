import 'dart:io';
import 'dart:isolate';

/// Tells how much memory Linux has to be able to give this process, which is
/// refused if that is more than the machine has.
Future<void> main() async {
  print(_promised() < 64 << 10);
  print(await Isolate.run(() => _promised() < 64 << 10));
}

/// The kilobytes of the mappings that the kernel accounts for.
int _promised() {
  var sum = 0, size = 0;
  for (final line in File('/proc/self/smaps').readAsLinesSync()) {
    final words = line.split(RegExp(' +'));
    if (words.first == 'Size:') size = int.parse(words[1]);
    if (words.first == 'VmFlags:' && words.contains('ac')) sum += size;
  }
  return sum;
}
