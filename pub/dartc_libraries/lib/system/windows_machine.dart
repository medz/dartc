part of 'system.dart';

/// The variables that the program started with, whose names have no case.
void _readWindowsVariables(void Function(String entry) add) {
  final block = _environmentStrings();
  for (var at = block; loadUint16(at) != 0; at += 2) {
    add(_wideTextAt(at));
    while (loadUint16(at) != 0) {
      at += 2;
    }
  }
  _freeEnvironment(block);
}

String? _windowsDirectory() {
  final (path, length) = _askText((place, size) {
    return _currentDirectory(size, place);
  });
  return length < 0 ? null : _wideText(path, 0, length);
}

/// Where the user keeps temporary files, without a separator at the end.
String windowsTemporaryDirectory() {
  final (path, length) = _askText((place, size) => _temporaryPath(size, place));
  return _wideText(path, 0, length - 1);
}

String _windowsHostName() {
  const ofNetwork = 1;
  final size = Bytes(4)..set32(0, 256);
  final name = Bytes(512);
  _computerName(ofNetwork, addressOf(name), addressOf(size));
  return _wideText(name, 0);
}

String _windowsVersion() {
  final version = Bytes(276)..set32(0, 276);
  _version(addressOf(version));
  final [major, minor, build] = [
    for (final at in const [4, 8, 12]) version.getUint32(at),
  ];
  return 'Windows $major.$minor (Build $build)';
}

/// Where the program lies. It may have been started through links.
String _windowsProgram() {
  final (path, length) = _askText((place, size) => _moduleName(0, place, size));
  final (place, end) = _resolveWindowsPath(
    toCString(_wideText(path, 0, length)),
  );
  return textOf(place, 0, end);
}

/// The first argument, which ends at a space unless it is in quotes.
String _windowsProgramName() {
  final line = _wideTextAt(_commandLine());
  return line.startsWith('"')
      ? line.substring(1).split('"').first
      : line.split(' ').first.split('\t').first;
}

const _thisProcess = -1;

(int, int) _windowsMemory() {
  // A `PROCESS_MEMORY_COUNTERS` with the peak and then the size of now.
  final counters = Bytes(72)..set32(0, 72);
  _memoryInfo(_thisProcess, addressOf(counters), counters.length);
  return (counters.getInt64(16), counters.getInt64(8));
}

/// Sleeps on a timer that is finer than the clock of the system.
void _sleepOnWindows(int nanoseconds) {
  const isFine = 2;
  const everyRight = 0x1f0003;
  final timer = _createTimer(0, 0, isFine, everyRight);
  // Negative for a time from now on.
  final due = Bytes(8)..set64(0, -((nanoseconds + 99) ~/ 100));
  _setTimer(timer, addressOf(due), 0, 0, 0, 0);
  _waitForObject(timer, 0xffffffff);
  _closeHandle(timer);
}

/// The zone that the user chose, with the rules of each year.
final class _WindowsZone() implements TimeZone {
  /// A `DYNAMIC_TIME_ZONE_INFORMATION`.
  late final _zone = () {
    final zone = Bytes(432);
    _dynamicTimeZone(addressOf(zone));
    return zone;
  }();

  /// A time in ticks and then a `SYSTEMTIME` of UTC and one of the zone.
  final _times = Bytes(40);

  // The years that a `SYSTEMTIME` can have.
  static const _last = 910692730085;

  @override
  int offsetAt(int time) {
    final inRange = time.clamp(-_ticksBefore1970 ~/ _ticksPerSecond, _last);
    final ticks = inRange * _ticksPerSecond + _ticksBefore1970;
    final (zone, times) = (_zone, _times..set64(0, ticks));
    _fileToSystemTime(addressOf(times), addressOf(times) + 8);
    _localSystemTime(
      addressOf(zone),
      addressOf(times) + 8,
      addressOf(times) + 24,
    );
    _systemToFileTime(addressOf(times) + 24, addressOf(times));
    return (_times.getInt64(0) - ticks) ~/ _ticksPerSecond;
  }

  @override
  String nameAt(int time) {
    final offset = offsetAt(time);
    // A `TIME_ZONE_INFORMATION` has minutes to add to the local time, and for
    // each half of the year a name, when it starts and more minutes.
    final (zone, rules) = (_zone, Bytes(172));
    _timeZoneForYear(_times.getUint16(24), addressOf(zone), addressOf(rules));
    final standard = -60 * (rules.getInt32(0) + rules.getInt32(84));
    return _wideText(rules, offset == standard ? 4 : 88);
  }
}

/// The mode of the console [file], or an error.
int _readConsoleMode(int file) {
  final mode = Bytes(4);
  final result = _called(_consoleMode(_handleOf(file), addressOf(mode)));
  return result < 0 ? result : mode.getUint32(0);
}

(int, int) _windowSize(int file) {
  // The first and last column and line of the window follow five numbers.
  final information = Bytes(22);
  final result = _called(_consoleInfo(_handleOf(file), addressOf(information)));
  if (result < 0) return (result, result);
  int length(int first, int last) =>
      information.getInt16(last) - information.getInt16(first) + 1;
  return (length(10, 14), length(12, 16));
}
