part of 'system.dart';

int _deviceControl(int file, int request, Bytes argument) => isDarwin
    ? _checked(_ioctl(file, request, addressOf(argument)))
    : systemCall(_Call.deviceControl, file, request, addressOf(argument));

/// The columns and lines of the terminal [file], or an error in both.
(int, int) terminalSize(int file) {
  final size = Bytes(8);
  final result = _deviceControl(file, isDarwin ? 0x40087468 : 0x5413, size);
  return result < 0 ? (result, result) : (size.getUint16(2), size.getUint16(0));
}

/// What a terminal does with the text that the user types.
enum TerminalOption(final int _mac, final int _linux) {
  echo(8, 8),
  echoNewline(0x10, 0x40),

  /// Whether a program gets the text by lines.
  lines(0x100, 2);

  int get _bit => isDarwin ? _mac : _linux;
}

// The options are in the fourth word of a `struct termios`, which has 64 bits
// on macOS and 32 on Linux.
int get _optionsAt => isDarwin ? 24 : 12;

int _readTerminal(int file, Bytes settings) =>
    _deviceControl(file, isDarwin ? 0x40487413 : 0x5401, settings);

/// 1 if [option] is on in the terminal [file], 0 if not, or an error.
int terminalOption(int file, TerminalOption option) {
  final settings = Bytes(72);
  final result = _readTerminal(file, settings);
  if (result < 0) return result;
  return settings.getUint32(_optionsAt) & option._bit == 0 ? 0 : 1;
}

int setTerminalOption(int file, TerminalOption option, {required bool isOn}) {
  final settings = Bytes(72);
  final result = _readTerminal(file, settings);
  if (result < 0) return result;
  final before = settings.getUint32(_optionsAt);
  settings.set32(
    _optionsAt,
    isOn ? before | option._bit : before & ~option._bit,
  );
  return _deviceControl(file, isDarwin ? 0x80487414 : 0x5402, settings);
}

bool isTerminal(int file) => _readTerminal(file, Bytes(72)) >= 0;
