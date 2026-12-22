part of 'system.dart';

/// Tells the local time.
abstract interface class TimeZone() {
  /// The seconds to add to UTC at [time], which counts seconds from the start
  /// of 1970.
  int offsetAt(int time);

  /// What the local time is called at [time].
  String nameAt(int time);
}

/// The time zone of the program.
final TimeZone localTimeZone = isWindows
    ? _WindowsZone()
    : isDarwin || isMobile
    ? _SystemZone()
    : _readZone();

/// Asks the C library of macOS, iOS or Android, which knows where the zone files
/// are and what the user chose.
final class _SystemZone() implements TimeZone {
  this {
    _tzset();
  }

  /// A `time_t` before a `struct tm`.
  final _bytes = Bytes(64);

  /// It fails if the year does not fit an `int` of C.
  bool _convert(int time) {
    _bytes.set64(0, time);
    return _localtime(addressOf(_bytes), addressOf(_bytes) + 8) != 0;
  }

  @override
  int offsetAt(int time) => _convert(time) ? _bytes.getInt64(48) : 0;

  @override
  String nameAt(int time) =>
      _convert(time) ? textAt(_bytes.getInt64(56)) : 'UTC';
}

/// One offset for all times.
final class const FixedZone(final int offset, final String name)
    implements TimeZone {
  static const utc = FixedZone(0, 'UTC');

  @override
  int offsetAt(int time) => offset;

  @override
  String nameAt(int time) => name;
}

/// The zone that TZ describes as POSIX says, or that of the system without it.
TimeZone _readZone() {
  final setting = environment['TZ'];
  if (setting == null) return _readZoneFile('/etc/localtime') ?? FixedZone.utc;
  final name = setting.startsWith(':') ? setting.substring(1) : setting;
  if (name.isEmpty) return FixedZone.utc;
  if (name.startsWith('/')) return _readZoneFile(name) ?? FixedZone.utc;
  return _readZoneFile('/usr/share/zoneinfo/$name') ??
      ZoneRule.parse(name) ??
      FixedZone.utc;
}

TimeZone? _readZoneFile(String path) {
  final file = readSystemFile(path);
  return file == null ? null : ZoneFile.parse(file.$1, file.$2);
}
