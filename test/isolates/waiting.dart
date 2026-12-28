import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// A collection follows a long chain whose links each leave an object for
/// later. The heap has room for all of these, but on Windows it takes that from
/// the system only where it is used.
Future<void> main() async {
  // Few objects wait for others here.
  final lists = [for (var i = 0; i < 1000000; i++) List.filled(8, i)];
  print(lists.last.last);
  print(!Platform.isWindows || _mostCommitted() < ProcessInfo.maxRss * 5 ~/ 4);
  follow();
  await Isolate.run(follow);
}

final class Link(final List<int> first, final Link? next);

void follow() {
  for (var round = 0; round < 3; round++) {
    Link? chain;
    for (var i = 0; i < 1000000; i++) {
      chain = Link([i], chain);
    }
    var sum = 0;
    for (var link = chain; link != null; link = link.next) {
      sum += link.first.single;
    }
    print(sum);
  }
}

/// The most memory that the process had from Windows at once.
int _mostCommitted() {
  final counters = ByteData(72)..setUint32(0, 72, Endian.host);
  if (_memoryInfo(-1, counters.buffer.asUint8List().address, 72) == 0) {
    throw StateError('no counters');
  }
  // The field PeakPagefileUsage.
  return counters.getUint64(64, Endian.host);
}

@Native<Int32 Function(IntPtr, Pointer<Uint8>, Uint32)>(
  symbol: 'K32GetProcessMemoryInfo',
  isLeaf: true,
)
external int _memoryInfo(int process, Pointer<Uint8> counters, int size);
