part of 'io.dart';

final Stdin _stdin = Stdin._(_Input(0, '', false));
final Stdout _stdout = Stdout._(1);
final Stdout _stderr = Stdout._(2);

/// The standard input of the program.
Stdin get stdin => IOOverrides.current?.stdin ?? _stdin;

/// The standard output of the program.
Stdout get stdout => IOOverrides.current?.stdout ?? _stdout;

/// Where the program tells its errors.
Stdout get stderr => IOOverrides.current?.stderr ?? _stderr;

/// What a standard stream or a socket is connected to.
final class const StdioType._(final String name) {
  static const terminal = StdioType._('terminal');
  static const pipe = StdioType._('pipe');
  static const file = StdioType._('file');
  static const other = StdioType._('other');

  @override
  String toString() => 'StdioType: $name';
}

/// The kind of a standard stream. Sockets count as pipes.
StdioType stdioType(object) => switch (object) {
  final Stdin input => _kindOf(input._file),
  final Stdout output => _kindOf(output._file),
  Socket() => .pipe,
  _ => .other,
};

StdioType _kindOf(int file) => switch (FileStatus.ofFile(file)?.kind) {
  .file => .file,
  .pipe || .socket => .pipe,
  .characters when isTerminal(file) => .terminal,
  _ => .other,
};

/// Whether the terminal on [file] understands ANSI escape sequences, as far as
/// its name tells.
bool _knowsEscapes(int file) {
  final terminal = environment['TERM'] ?? '';
  return isTerminal(file) &&
      const ['xterm', 'screen', 'rxvt', 'tmux'].any(terminal.contains);
}

/// The input of the program: a stream, or read synchronously, but not both.
class Stdin._(final _Input _input) extends Stream<List<int>> {
  int get _file => _input.file;

  late final Stream<List<int>> _stream = _kindOf(_file) == .file
      ? _fileInput(_file, '', null)
      : _input.stream;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  /// Waits for a line, which ends with a line feed that may follow a carriage
  /// return. Null at the end of the input.
  String? readLineSync({
    Encoding encoding = systemEncoding,
    bool retainNewlines = false,
  }) {
    const lineFeed = 10;
    const carriageReturn = 13;
    final line = BytesBuilder();
    while (true) {
      final byte = readByteSync();
      if (byte < 0) {
        if (line.isEmpty) return null;
        break;
      }
      line.addByte(byte);
      if (byte == lineFeed) break;
    }
    final bytes = line.takeBytes();
    var end = bytes.length;
    if (!retainNewlines && bytes.last == lineFeed) {
      end--;
      if (end > 0 && bytes[end - 1] == carriageReturn) end--;
    }
    return encoding.decode(Uint8List.sublistView(bytes, 0, end));
  }

  /// Waits for a byte. Gives -1 at the end of the input.
  int readByteSync() {
    // More than one would be lost for a program that gets this input next.
    final byte = Bytes(1);
    while (true) {
      final result = readFile(_file, byte, 0, 1);
      if (result == -ErrorCode.again) {
        waitForFile(_file, forWriting: false);
      } else if (result < 0) {
        throw StdinException('Error reading from stdin', _osError(-result));
      } else {
        return result == 0 ? -1 : byte.getUint8(0);
      }
    }
  }

  bool _get(TerminalOption option) {
    final result = terminalOption(_file, option);
    if (result < 0) {
      throw StdinException('Error getting terminal mode', _osError(-result));
    }
    return result == 1;
  }

  void _set(TerminalOption option, bool isOn) {
    final result = setTerminalOption(_file, option, isOn: isOn);
    if (result < 0) {
      throw StdinException('Error setting terminal mode', _osError(-result));
    }
  }

  /// Whether the terminal shows what the user types.
  bool get echoMode => _get(.echo);
  set echoMode(bool echoMode) => _set(.echo, echoMode);

  /// Whether it shows new lines without [echoMode] too.
  bool get echoNewlineMode => _get(.echoNewline);
  set echoNewlineMode(bool echoNewlineMode) =>
      _set(.echoNewline, echoNewlineMode);

  /// Whether the program gets text only once a line ends.
  bool get lineMode => _get(.lines);
  set lineMode(bool lineMode) => _set(.lines, lineMode);

  bool get supportsAnsiEscapes => _knowsEscapes(_file);
  bool get hasTerminal => isTerminal(_file);
}

/// An output of the program. A write waits until the system has taken it.
class Stdout._(final int _file) implements IOSink {
  late final _sink = _IOSink(_DirectOutput(_file), utf8);
  late final IOSink _later = _IOSink(_SharedOutput(_file), utf8);

  /// The same output without a wait.
  IOSink get nonBlocking => _later;

  bool get hasTerminal => isTerminal(_file);
  bool get supportsAnsiEscapes => _knowsEscapes(_file);
  int get terminalColumns => _size.$1;
  int get terminalLines => _size.$2;

  (int, int) get _size {
    final size = terminalSize(_file);
    if (size.$1 < 0) {
      throw StdoutException('Could not get terminal size', _osError(-size.$1));
    }
    return size;
  }

  var _lineTerminator = '\n';

  /// What stands for a line feed in text, `'\n'` or `'\r\n'`.
  String get lineTerminator => _lineTerminator;
  set lineTerminator(String lineTerminator) {
    if (lineTerminator != '\n' && lineTerminator != '\r\n') {
      throw ArgumentError.value(
        lineTerminator,
        'lineTerminator',
        r"Neither '\n' nor '\r\n'",
      );
    }
    _lineTerminator = lineTerminator;
  }

  /// Whether the last text ended with a carriage return, so that a line feed
  /// next is complete.
  var _endsWithReturn = false;

  @override
  Encoding get encoding => _sink.encoding;
  @override
  set encoding(Encoding encoding) => _sink.encoding = encoding;

  @override
  void write(Object? object) {
    final text = '$object';
    if (text.isEmpty) return;
    _sink.write(_lineTerminator == '\n' ? text : _terminated(text));
    _endsWithReturn = text.endsWith('\r');
  }

  String _terminated(String text) {
    final result = StringBuffer();
    var start = 0;
    for (var i = text.indexOf('\n'); i >= 0; i = text.indexOf('\n', i + 1)) {
      final isComplete = i == 0 ? _endsWithReturn : text[i - 1] == '\r';
      if (isComplete) continue;
      result
        ..write(text.substring(start, i))
        ..write(_lineTerminator);
      start = i + 1;
    }
    result.write(text.substring(start));
    return result.toString();
  }

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeAll(Iterable objects, [String sep = '']) =>
      write(objects.join(sep));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void addError(error, [StackTrace? stackTrace]) =>
      _sink.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) => _sink.addStream(stream);

  @override
  Future flush() => _sink.flush();

  @override
  Future close() => _sink.close();

  @override
  Future get done => _sink.done;
}

/// Writes to a descriptor at once.
final class _DirectOutput(final int _file)
    implements StreamConsumer<List<int>> {
  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final added = Completer<void>();
    late final StreamSubscription<List<int>> source;
    void fail(Object error, StackTrace trace) {
      source.cancel().ignore();
      added.completeError(error, trace);
    }

    source = stream.listen(
      (data) {
        final (bytes, at) = _memoryOf(_bytesFrom(data, 0, data.length));
        final result = writeWholeFile(_file, bytes, at, data.length);
        if (result < 0) {
          fail(_failure(-result, 'writeFrom failed', ''), StackTrace.current);
        }
      },
      onError: fail,
      onDone: added.complete,
    );
    return added.future;
  }

  // The program may still print.
  @override
  Future<void> close() async {}
}

/// Writes to a descriptor of the program whenever that needs no wait.
final class _SharedOutput(final int _file)
    implements StreamConsumer<List<int>> {
  late final _writer = _SharedWriter(_file, '');

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final added = Completer<void>();
    _writer._take(stream.listen(null), added);
    return added.future;
  }

  @override
  Future<void> close() async {}
}

/// An operation of [Stdout] failed.
class const StdoutException(final String message, [final OSError? osError])
    implements IOException {
  @override
  String toString() =>
      _describe('StdoutException', message, null) +
      (osError == null ? '' : ' ($osError)');
}

/// An operation of [Stdin] failed.
class const StdinException(final String message, [final OSError? osError])
    implements IOException {
  @override
  String toString() =>
      _describe('StdinException', message, null) +
      (osError == null ? '' : ' ($osError)');
}

/// The encoding of text for the system, which is UTF-8 on all targets.
const SystemEncoding systemEncoding = SystemEncoding();

/// The encoding that the system uses.
final class const SystemEncoding() extends Encoding {
  @override
  String get name => 'system';

  @override
  List<int> encode(String input) => encoder.convert(input);
  @override
  String decode(List<int> encoded) => decoder.convert(encoded);

  @override
  Converter<String, List<int>> get encoder => const Utf8Encoder();
  @override
  Converter<List<int>, String> get decoder => const Utf8Decoder();
}
