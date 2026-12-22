part of 'system.dart';

/// Whom to ask for names, and how. The file `/etc/resolv.conf` tells it on
/// Linux, as resolv.conf(5) describes.
final class _Resolution(
  final List<SocketAddress> servers, {

  /// What may stand behind a name.
  final List<String> domains = const [],

  /// From how many dots on a name is first tried as it is.
  final int leastDots = 1,
  final int seconds = 5,
  final int attempts = 2,
}) {
  static _Resolution get system {
    final servers = <SocketAddress>[];
    var domains = <String>[];
    var leastDots = 1;
    var seconds = 5;
    var attempts = 2;
    for (final words in _wordsOf('/etc/resolv.conf')) {
      final values = words.sublist(1);
      switch (words[0]) {
        case 'nameserver' when values.isNotEmpty && servers.length < 3:
          if (parseAddress(values[0]) case final address?) {
            servers.add(
              SocketAddress(
                address.family,
                address.address,
                _port,
                scope: address.scope,
              ),
            );
          }
        case 'search' || 'domain':
          domains = values;
        case 'options':
          for (final option in values) {
            final number = int.tryParse(option.split(':').last) ?? 0;
            if (option.startsWith('ndots:')) leastDots = min(number, 15);
            if (option.startsWith('timeout:')) seconds = number.clamp(1, 30);
            if (option.startsWith('attempts:')) attempts = number.clamp(1, 5);
          }
      }
    }
    if (servers.isEmpty) {
      servers.add(parseAddress('127.0.0.1', port: _port)!);
    }
    return _Resolution(
      servers,
      domains: domains,
      leastDots: leastDots,
      seconds: seconds,
      attempts: attempts,
    );
  }

  static const _port = 53;

  /// The full names that [name] can mean, in the order to try them.
  List<String> candidates(String name) {
    if (name.endsWith('.')) return [name.substring(0, name.length - 1)];
    final longer = [for (final domain in domains) '$name.$domain'];
    final dots = '.'.allMatches(name).length;
    return dots >= leastDots ? [name, ...longer] : [...longer, name];
  }
}

/// The words of each line of a file of the system, without comments.
Iterable<List<String>> _wordsOf(String path) sync* {
  final contents = readSystemFile(path);
  if (contents == null) return;
  for (final line in textOf(contents.$1, 0, contents.$2).split('\n')) {
    final words = line
        .split(RegExp('[#;]'))
        .first
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isNotEmpty) yield words;
  }
}

/// The lines of `/etc/hosts`, each an address and its names.
Iterable<(SocketAddress, List<String>)> readHosts() sync* {
  for (final words in _wordsOf('/etc/hosts')) {
    if (parseAddress(words[0]) case final address?) {
      yield (address, words.sublist(1));
    }
  }
}

/// The address that [text] writes in numbers, or null.
SocketAddress? parseAddress(String text, {int port = 0}) {
  final separator = text.indexOf('%');
  final number = separator < 0 ? text : text.substring(0, separator);
  final isIpv6 = number.contains(':');
  final List<int> bytes;
  try {
    bytes = isIpv6
        ? Uri.parseIPv6Address(number)
        : Uri.parseIPv4Address(number);
  } on FormatException {
    return null;
  }
  var scope = 0;
  if (separator >= 0) {
    if (!isIpv6) return null;
    final name = text.substring(separator + 1);
    final index =
        int.tryParse(name) ??
        listInterfaces()
            .where((entry) => entry.name == name)
            .firstOrNull
            ?.index;
    if (index == null) return null;
    scope = index;
  }
  final address = Bytes(bytes.length);
  for (final (i, byte) in bytes.indexed) {
    address.set8(i, byte);
  }
  return SocketAddress(isIpv6 ? .ipv6 : .ipv4, address, port, scope: scope);
}

/// Speaks with the servers itself: with packets, and with a connection if the
/// answer does not fit in one.
/// [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035)
final class _PacketQuery(
  final _Resolution _resolution,
  String name,
  final int _type,
) extends NameQuery {
  this : _names = _resolution.candidates(name), super._() {
    _ask();
  }

  final List<String> _names;

  /// The name that is asked for, and how often servers were asked for it.
  var _name = 0;
  var _attempt = 0;

  /// The current socket, or -1.
  var _socket = -1;
  var _deadline = 0;

  late Bytes _question;

  /// Whether the socket is a connection, on which each message has its length
  /// in front.
  var _isStream = false;
  var _sent = 0;
  late Bytes _answer;
  var _received = 0;

  static const _header = 12;
  static const _mostPacket = 4096;

  @override
  int get file => _socket;

  @override
  bool get awaitsWriting => _sent < _question.length;

  @override
  int get nanosecondsLeft => max(0, _deadline - monotonicNanoseconds());

  /// Asks the next server that can be reached.
  void _ask() {
    final servers = _resolution.servers;
    while (_attempt < servers.length * _resolution.attempts) {
      final question = _writeQuestion(_names[_name]);
      if (question == null) return _nextName();
      _question = question;
      if (_open(isStream: false)) return;
      _attempt++;
    }
    failure = NameQuery._noAnswer;
    _finish();
  }

  void _nextName() {
    close();
    if (++_name == _names.length) return _finish();
    _attempt = 0;
    _ask();
  }

  void _nextServer() {
    close();
    _attempt++;
    _ask();
  }

  bool _open({required bool isStream}) {
    close();
    _isStream = isStream;
    _sent = 0;
    _received = 0;
    _answer = Bytes(isStream ? 2 : _mostPacket);
    final server = _resolution.servers[_attempt % _resolution.servers.length];
    _socket = openSocket(server.family, isStream ? .stream : .datagram);
    if (_socket < 0) return false;
    _deadline = monotonicNanoseconds() + _resolution.seconds * 1000000000;
    // The connection lets only answers of this server through.
    final result = connectSocket(_socket, server);
    if (result < 0 && result != -ErrorCode.inProgress) return false;
    if (!isStream) return _send();
    return true;
  }

  /// Sends what is left of the question. False if that fails.
  bool _send() {
    final result = writeSocket(
      _socket,
      _question,
      _sent,
      _question.length - _sent,
    );
    if (result > 0) _sent += result;
    return result >= 0 || result == -ErrorCode.again;
  }

  /// The message that asks for [name], or null if it is no name.
  Bytes? _writeQuestion(String name) {
    final parts = name.split('.');
    final encoded = [for (final part in parts) toCString(part)];
    // Each part has its length in front, and the zero at its end is left out.
    final size = encoded.fold(1, (sum, part) => sum + part.length);
    const most = 255;
    if (size > most) return null;
    final question = Bytes(_header + size + 4);
    fillRandom(_identity);
    question
      ..copy(0, _identity, 0, 2)
      // Let the server ask others.
      ..set8(2, 1)
      ..set8(5, 1);
    var at = _header;
    for (final part in encoded) {
      final length = part.length - 1;
      if (length == 0 || length > 63) return null;
      question
        ..set8(at, length)
        ..copy(at + 1, part, 0, length);
      at += 1 + length;
    }
    const internet = 1;
    return question
      ..set8(at + 2, _type)
      ..set8(at + 4, internet);
  }

  final _identity = Bytes(2);

  @override
  void proceed() {
    if (nanosecondsLeft == 0) return _nextServer();
    if (awaitsWriting) {
      if (!_send()) _nextServer();
      return;
    }
    final count = readFile(
      _socket,
      _answer,
      _received,
      _answer.length - _received,
    );
    if (count == -ErrorCode.again) return;
    if (count < 0 || _isStream && count == 0) return _nextServer();
    if (!_isStream) return _read(_answer, count);
    _received += count;
    if (_received < _answer.length) return;
    if (_answer.length == 2) {
      // The length of the message, which comes next.
      final size = _number(_answer, 0);
      _answer = Bytes(2 + size)..copy(0, _answer, 0, 2);
      if (size == 0) _nextServer();
      return;
    }
    final size = _answer.length - 2;
    _read(Bytes(size)..copy(0, _answer, 2, size), size);
  }

  static int _number(Bytes bytes, int at) =>
      bytes.getUint8(at) << 8 | bytes.getUint8(at + 1);

  void _read(Bytes answer, int length) {
    // Anything that does not answer this question is left out.
    final start = _isStream ? 2 : 0;
    if (length < _header ||
        _number(answer, 0) != _number(_question, start) ||
        answer.getUint8(2) & 0x80 == 0) {
      return;
    }
    const isCut = 2;
    if (!_isStream && answer.getUint8(2) & isCut != 0) {
      final size = _question.length;
      _question = Bytes(2 + size)
        ..set8(0, size >> 8)
        ..set8(1, size)
        ..copy(2, _question, 0, size);
      if (!_open(isStream: true)) _nextServer();
      return;
    }
    const noSuchName = 3;
    final code = answer.getUint8(3) & 15;
    if (code == noSuchName) return _nextName();
    if (code != 0 || !_readRecords(answer, length)) return _nextServer();
    addresses.isEmpty && name == null ? _nextName() : _finish();
  }

  /// Takes the records of the kind asked for, for whatever name: the others
  /// before them tell that it is another one of the same. False if the answer
  /// is damaged.
  bool _readRecords(Bytes answer, int length) {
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
      if (_number(answer, name.$2) == _type) _take(_type, answer, at, size);
      at += size;
    }
    return true;
  }

  @override
  void close() {
    if (_socket >= 0) closeFile(_socket);
    _socket = -1;
  }
}
