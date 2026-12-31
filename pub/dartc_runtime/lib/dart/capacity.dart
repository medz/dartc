part of 'runtime.dart';

/// How many threads can run now, which says how many the pool takes.

external int systemSetting(int name);
external int affinityOf(int process, int bytes, int mask);
external int hostLoad(int information);
external int systemValue(
  int name,
  int names,
  int value,
  int size,
  int changed,
  int changedSize,
);

external int openAt(int directory, int path, int flags, int mode);
external int readFile(int file, int to, int bytes);
external int closeFile(int file);

/// The address of the path of the list that [online] reads.
external int onlineFile();

/// How many threads besides the one that asks can run now. Under contention
/// this is the share of the host's work that is runnable, where a system tells
/// the load.
int processors() {
  if (isWindows) return _allProcessors;
  final allowed = _isLinux ? _permitted() : _allProcessors;
  if (allowed <= 0) return 0;
  final int average, scale;
  if (_isLinux) {
    // The first load of struct sysinfo.
    final information = stackWords(14);
    if (_status(hostLoad(information)) != 0) return allowed;
    average = loadInt64(information + 8);
    scale = 1 << 16;
  } else {
    // CTL_VM, VM_LOADAVG. The scale follows three words of 32 bits.
    final load = stackWords(3), name = stackWords(1), size = stackWords(1);
    store64(name, 2 << 32 | 2);
    store64(size, 24);
    if (_status(systemValue(name, 2, load, size, 0, 0)) != 0) return allowed;
    average = loadUint32(load);
    scale = loadInt64(load + 16);
  }
  final demand = quotient(average, scale) + 1;
  if (demand > allowed) {
    final all = _isLinux ? online(allowed) : allowed;
    if (demand > all) return quotient(allowed * all, demand);
  }
  return allowed;
}

/// The words that one read of the list takes.
const _readWords = 16;

int get _allProcessors => systemSetting(58);

/// How many processors this process may use. The kernel gives the number of
/// bytes that it wrote.
int _permitted() {
  final mask = stackWords(128), size = affinityOf(0, 1024, mask);
  if (size <= 0) return 0;
  final end = mask + size;
  var at = mask, count = 0;
  do {
    for (var word = loadInt64(at); word != 0; word &= word - 1) {
      count++;
    }
    at += 8;
  } while (at < end);
  return count;
}

/// How many processors the host has online, but at least [allowed]. The load is
/// that of the whole host, even in a smaller set. The list has numbers and
/// ranges, and a read can end within one. What is not such a list counts for
/// nothing.
int online(int allowed) {
  if (!_isLinux) return allowed;
  const closeOnExec = 0x80000, nonblock = 0x800;
  final file = openAt(-100, onlineFile(), closeOnExec | nonblock, 0);
  if (file < 0) return allowed;
  final buffer = stackWords(_readWords);
  var total = 0, first = -1, number = -1, count = allowed;
  reading:
  while (true) {
    final size = readFile(file, buffer, _readWords * 8);
    if (size == -4) continue;
    if (size <= 0) break;
    var at = buffer;
    do {
      final byte = loadUint8(at++), digit = byte - 48;
      if (digit >= 0 && digit <= 9) {
        number = (number < 0 ? 0 : number) * 10 + digit;
        // The mask above has no more.
        if (number >= 8192) break reading;
      } else if (byte == 45) {
        if (number < 0 || first >= 0) break reading;
        first = number;
        number = -1;
      } else {
        final last = number - (first < 0 ? number : first);
        if (number | last < 0) break reading;
        total += last + 1;
        if (byte == 10 && total > count) count = total;
        if (byte != 44) break reading;
        first = number = -1;
      }
    } while (at < buffer + size);
  }
  closeFile(file);
  return count;
}
