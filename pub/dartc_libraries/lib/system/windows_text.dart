part of 'system.dart';

/// The outcome of a call of Windows that gives zero if it fails. A path that
/// leads nowhere has one code here, and so has a name that is taken.
int _called(int result) => result != 0 ? result : -_failureCode();

/// The outcome of [call] with the path of C at the start of [path].
int _calledFor(Bytes path, int Function(int name) call) {
  final name = _widePath(path);
  return _called(call(addressOf(name)));
}

int _failureCode() => switch (_lastError()) {
  3 => ErrorCode.noFile,
  80 => ErrorCode.exists,
  final code => code,
};

const _utf8Page = 65001;

/// The text of C at the start of [text] in UTF-16, with a zero at the end.
Bytes _wide(Bytes text) {
  final count = _multiByteToWide(_utf8Page, 0, addressOf(text), -1, 0, 0);
  final wide = Bytes(2 * count);
  _multiByteToWide(_utf8Page, 0, addressOf(text), -1, addressOf(wide), count);
  return wide;
}

/// The [count] units of UTF-16 from [start] in [wide] in the code [page].
Bytes _narrow(Bytes wide, int start, int count, [int page = _utf8Page]) {
  if (count == 0) return Bytes(0);
  int convert(int to, int size) =>
      _wideToMultiByte(page, 0, addressOf(wide) + start, count, to, size, 0, 0);
  final bytes = Bytes(convert(0, 0));
  convert(addressOf(bytes), bytes.length);
  return bytes;
}

/// How many units come before the zero from [start] in [wide].
int _wideLength(Bytes wide, int start) {
  var end = start;
  while (wide.getUint16(end) != 0) {
    end += 2;
  }
  return (end - start) >> 1;
}

String _wideText(Bytes wide, int start, [int? count]) {
  final bytes = _narrow(wide, start, count ?? _wideLength(wide, start));
  return textOf(bytes, 0, bytes.length);
}

/// The text in UTF-16 at [address] up to a zero.
String _wideTextAt(int address) {
  var count = 0;
  while (loadUint16(address + 2 * count) != 0) {
    count++;
  }
  return _wideText(.at(address, 2 * count + 2), 0, count);
}

/// The text that [ask] writes. It gets a place and its size in units and gives
/// the length, or the size that it needs, or zero if it fails.
(Bytes, int) _askText(int Function(int place, int size) ask) {
  var size = 260;
  while (true) {
    final text = Bytes(2 * size);
    final length = _called(ask(addressOf(text), size));
    if (length < size) return (text, length);
    size = length + 1;
  }
}

/// The path of C at the start of [path] for a call. Only one that starts with
/// `\\?\` may be longer than 260 units, and that must be complete.
Bytes _widePath(Bytes path) {
  const longest = 247;
  final wide = _wide(path);
  if (wide.length <= 2 * longest) return wide;
  final (full, length) = _askText(
    (place, size) => _fullPath(addressOf(wide), size, place, 0),
  );
  const separator = 0x5c;
  final isShared =
      full.getUint16(0) == separator && full.getUint16(2) == separator;
  if (length < 0 || isShared && full.getUint16(4) == 0x3f) return wide;
  final prefix = _wide(toCString(isShared ? r'\\?\UNC' : r'\\?\'));
  final skipped = isShared ? 2 : 0;
  final start = prefix.length - 2;
  return Bytes(start + 2 * length + 2 - skipped)
    ..copy(0, prefix, 0, start)
    ..copy(start, full, skipped, 2 * length + 2 - skipped);
}

/// The complete path that [path] has by now.
String absoluteWindowsPath(String path) {
  final wide = _wide(toCString(path));
  final (full, length) = _askText(
    (place, size) => _fullPath(addressOf(wide), size, place, 0),
  );
  return _wideText(full, 0, length);
}

String _windowsMessage(int code) {
  const fromSystem = 0x1000;
  const withoutArguments = 0x200;
  final text = Bytes(2 * 512);
  final length = _formatMessage(
    fromSystem | withoutArguments,
    0,
    code,
    0,
    addressOf(text),
    512,
    0,
  );
  return length == 0
      ? 'Unknown error $code'
      : _wideText(text, 0, length).trimRight();
}

/// Stands for the code page that is active for this program.
const _activePage = 0;

/// Whether the active code page of Windows is UTF-8.
bool get usesUtf8 => _codePage() == _utf8Page;

/// Which bytes start a character of two bytes there.
final List<bool> pageLeads = [
  for (var byte = 0; byte < 256; byte++) _isLead(byte) != 0,
];

Bytes encodeForPage(String text) =>
    _narrow(_wideString(text), 0, text.length, _activePage);

String decodeFromPage(Bytes bytes, int start, int count) {
  if (count == 0) return '';
  // No byte gives more than one unit.
  final wide = Bytes(2 * count);
  final units = _multiByteToWide(
    _activePage,
    0,
    addressOf(bytes) + start,
    count,
    addressOf(wide),
    count,
  );
  return _wideText(wide, 0, units);
}
