part of 'system.dart';

/// The kinds of records of the domain name system that the libraries ask for.
abstract final class NameRecord() {
  static const ipv4 = 1;
  static const pointer = 12;
  static const ipv6 = 28;
}

/// A question to the domain name system.
///
/// Whoever asks waits for [file] and then calls [proceed], until [isOver].
abstract class NameQuery._() {
  /// Asks for the addresses or, for [NameRecord.pointer], the name of [name].
  factory(String name, int type) => isDarwin
      ? _ServiceQuery(name, type)
      : isWindows
      ? _WindowsQuery(name, type)
      : isMobile
      ? _NetworkQuery(name, type)
      : _PacketQuery(_Resolution.system, name, type);

  /// Asks [servers] themselves.
  factory toServers(List<SocketAddress> servers, String name, int type) =>
      _PacketQuery(_Resolution(servers), name, type);

  final addresses = <SocketAddress>[];
  String? name;

  /// Why there is no answer.
  String? failure;
  var isOver = false;

  /// What to wait for, which every step can change.
  int get file;
  bool get awaitsWriting;

  /// How long to wait at most.
  int get nanosecondsLeft;

  /// Goes on once the file is ready or the time is over.
  void proceed();

  /// Gives up, if it is not over.
  void close();

  void _take(int type, Bytes bytes, int at, int length) {
    if (type == NameRecord.pointer) {
      name = _readName(bytes, at)?.$1;
    } else {
      addresses.add(
        SocketAddress(
          type == NameRecord.ipv4 ? .ipv4 : .ipv6,
          Bytes(length)..copy(0, bytes, at, length),
          0,
        ),
      );
    }
  }

  // RFC 1035, 4.1.1.
  static const _header = 12;

  static int _number(Bytes bytes, int at) =>
      bytes.getUint8(at) << 8 | bytes.getUint8(at + 1);

  /// Takes the records of the kind [type], for whatever name: the others
  /// before them tell that it is another one of the same. False if the answer
  /// is damaged.
  bool _readRecords(Bytes answer, int length, int type) {
    var at = _header;
    for (var left = _number(answer, 4); left > 0; left--) {
      final name = _readName(answer, at);
      if (name == null) return false;
      at = name.$2 + 4;
    }
    for (var left = _number(answer, 6); left > 0; left--) {
      final name = _readName(answer, at);
      if (name == null || name.$2 + 10 > length) return false;
      at = name.$2 + 10;
      final size = _number(answer, at - 2);
      if (at + size > length) return false;
      if (_number(answer, name.$2) == type) _take(type, answer, at, size);
      at += size;
    }
    return true;
  }

  static const _noName = 'No such name';
  static const _noAnswer = 'No server answers';

  void _finish() {
    if (addresses.isEmpty && name == null) failure ??= _noName;
    isOver = true;
    close();
  }

  /// Waits for the end itself.
  void run() {
    while (!isOver) {
      waitForFile(file, forWriting: awaitsWriting, most: nanosecondsLeft);
      proceed();
    }
  }
}

/// The name that starts at [at] and the place after it, or null if it is none.
/// [RFC 1035, 4.1.4](https://www.rfc-editor.org/rfc/rfc1035#section-4.1.4)
(String, int)? _readName(Bytes bytes, int at) {
  final parts = <String>[];
  int? after;
  var place = at;
  // Each reference goes back, so that they end.
  var limit = at;
  while (place < bytes.length) {
    final length = bytes.getUint8(place);
    if (length >= 0xc0) {
      if (place + 2 > bytes.length) return null;
      after ??= place + 2;
      place = (length & 0x3f) << 8 | bytes.getUint8(place + 1);
      if (place >= limit) return null;
      limit = place;
    } else if (length == 0) {
      return (parts.join('.'), after ?? place + 1);
    } else {
      if (length > 63 || place + 1 + length > bytes.length) return null;
      parts.add(textOf(bytes, place + 1, place + 1 + length));
      place += 1 + length;
    }
  }
  return null;
}

/// Asks the service of macOS, which knows how each network resolves names.
final class _ServiceQuery(String name, final int _type) extends NameQuery {
  this : super._() {
    const givesUp = 0x10000;
    // Tells at once that a name does not exist.
    const withIntermediates = 0x1000;
    const internet = 1;
    final text = toCString(name);
    final error = _dnsServiceQueryRecord(
      addressOf(_reference),
      givesUp | withIntermediates,
      0,
      addressOf(text),
      _type,
      internet,
      _callback,
      0,
    );
    if (error != 0) {
      failure = NameQuery._noAnswer;
      isOver = true;
    }
  }

  final _reference = Bytes(8);

  @override
  late final file = _dnsServiceRefSockFD(_reference.getInt64(0));

  @override
  bool get awaitsWriting => false;

  @override
  int get nanosecondsLeft => -1;

  /// The query whose answers the service gives. It does so only while
  /// [proceed] runs.
  static _ServiceQuery? _current;

  static final _callback =
      Pointer.fromFunction<
            Void Function(
              IntPtr,
              Uint32,
              Uint32,
              Int32,
              IntPtr,
              Uint16,
              Uint16,
              Uint16,
              IntPtr,
              Uint32,
              IntPtr,
            )
          >(_receive)
          .address;

  static void _receive(
    int reference,
    int flags,
    int interface,
    int error,
    int name,
    int type,
    int kind,
    int length,
    int data,
    int seconds,
    int context,
  ) => _current!._answer(flags, error, type, length, data);

  @override
  void proceed() {
    _current = this;
    final error = _dnsServiceProcessResult(_reference.getInt64(0));
    _current = null;
    if (error != 0 && !isOver) {
      failure = NameQuery._noAnswer;
      _finish();
    } else if (_isDone && !isOver) {
      _finish();
    }
  }

  var _isDone = false;

  void _answer(int flags, int error, int type, int length, int data) {
    const isAdded = 2;
    const moreComes = 1;
    const timeout = -65568;
    if (error == 0 && type == _type && flags & isAdded != 0) {
      _take(type, Bytes.at(data, length), 0, length);
      _isDone = flags & moreComes == 0;
    } else if (error != 0) {
      if (error == timeout) failure = NameQuery._noAnswer;
      _isDone = true;
    }
  }

  @override
  void close() {
    final reference = _reference.getInt64(0);
    if (reference == 0) return;
    _dnsServiceRefDeallocate(reference);
    _reference.set64(0, 0);
  }
}
