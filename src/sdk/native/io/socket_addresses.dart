// Addresses of sockets: as text, as the system has them, and looked up.
import 'dart:_heap/machine.dart'
    show load16, load32, load32Signed, load64, load8;
import 'dart:_heap/machine.dart' show store16, store32, store64, store8;
import 'dart:_heap/objects.dart' show lookupEntry;
import 'dart:_internal' show startNativeThread;
import 'dart:ffi' show Int32, Int64, Native, Uint32, Void;

@Native<Int32 Function(Int32, Int64, Int64)>(symbol: 'inet_pton')
external int _textToAddress(int family, int text, int address);

@Native<Int64 Function(Int32, Int64, Int64, Uint32)>(symbol: 'inet_ntop')
external int _addressToText(int family, int address, int text, int size);

@Native<Int32 Function(Int32, Int32, Int32, Int64)>(symbol: 'socketpair')
external int _lookupSockets(int family, int type, int protocol, int pair);

@Native<Int64 Function(Int32)>(symbol: 'gai_strerror')
external int _lookUpErrorText(int code);

@Native<Int32 Function(Int64, Uint32, Int64, Uint32, Int64, Uint32, Int32)>(
  symbol: 'getnameinfo',
)
external int _nameOf(
  int address,
  int length,
  int host,
  int hostSize,
  int service,
  int serviceSize,
  int flags,
);

@Native<Int32 Function(Int64)>(symbol: 'getifaddrs')
external int _interfaces(int result);

@Native<Void Function(Int64)>(symbol: 'freeifaddrs')
external void _freeInterfaces(int list);

@Native<Int32 Function(Int64)>(symbol: 'if_nametoindex')
external int _interfaceIndex(int name);

const _afInet = 2, _afUnix = 1, _streamSocket = 1, _datagramSocket = 2;

/// The family of addresses of [raw], which has 4 or 16 bytes.
int _familyOf(Uint8List raw) => raw.length == 4 ? _afInet : _afInet6;

/// [raw] with [port] as the system has it: where and of how many bytes.
(int, int) _socketAddress(Uint8List raw, int port, [int scope = 0]) {
  final isIPv4 = raw.length == 4, length = isIPv4 ? 16 : 28;
  final address = _allocateBytes(length);
  for (var i = 0; i < length; i += 4) {
    store32(address + i, 0);
  }
  _setFamily(address, _familyOf(raw), length);
  store8(address + 2, port >> 8 & 0xff);
  store8(address + 3, port & 0xff);
  final at = address + (isIPv4 ? 4 : 8);
  for (var i = 0; i < raw.length; i++) {
    store8(at + i, raw[i]);
  }
  if (!isIPv4) store32(address + 24, scope);
  return (address, length);
}

/// The address at [address] as its type, text, bytes and port, or null if it
/// is not of the internet.
(int, String, Uint8List, int)? _addressAt(int address) {
  final family = _familyAt(address);
  if (family != _afInet && family != _afInet6) return null;
  final isIPv4 = family == _afInet;
  final raw = _bytesAt(address + (isIPv4 ? 4 : 8), isIPv4 ? 4 : 16);
  final port = load8(address + 2) << 8 | load8(address + 3);
  return (isIPv4 ? 0 : 1, _InternetAddress._rawAddrToString(raw), raw, port);
}

@patch
class _InternetAddress {
  @patch
  static String _rawAddrToString(Uint8List address) {
    final text = _allocateBytes(64);
    final result = _addressToText(
      _familyOf(address),
      dataAddress(address),
      text,
      64,
    );
    final told = result == 0 ? '' : _textAt(text);
    _freeBytes(text);
    return told;
  }

  @patch
  static dynamic _parseScopedLinkLocalAddress(String address) {
    final name = address.substring(address.indexOf('%') + 1);
    // A zone is the number of an interface, or its name.
    if (int.tryParse(name) case final index?) return index;
    final text = _cString(name);
    final index = _interfaceIndex(text);
    _freeBytes(text);
    return index == 0 ? _failure() : index;
  }

  @patch
  static Uint8List? _parse(String address) {
    final text = _cString(address);
    final raw = Uint8List(16);
    Uint8List? found;
    if (_textToAddress(_afInet, text, dataAddress(raw)) == 1) {
      found = raw.sublist(0, 4);
    } else if (_textToAddress(_afInet6, text, dataAddress(raw)) == 1) {
      found = raw;
    }
    _freeBytes(text);
    return found;
  }
}

@patch
class RawSocketOption {
  @patch
  static int _getNativeOptionValue(int key) =>
      [_solSocket, 0, _ipMulticastIf, 41, _ipv6MulticastIf, 6, 17][key];
}

/// Resolves [host] on a native thread. Each datagram is a sockaddr except the
/// last, which holds the four-byte getaddrinfo status.
Future<Object?> _lookUpHost(String host, int type) {
  if (_lookupSockets(_afUnix, _datagramSocket, 0, _buffer) < 0) {
    return Future.value(_response(_failure()));
  }
  final reader = load32(_buffer), writer = load32(_buffer + 4);
  if (_controlFile(reader, _setDescriptorFlags, _closeOnRun) < 0 ||
      _controlFile(writer, _setDescriptorFlags, _closeOnRun) < 0) {
    final error = _failure();
    _closeFile(reader);
    _closeFile(writer);
    return Future.value(_response(error));
  }
  final request = _allocateBytes(80), hints = request + 24;
  final name = _cString(host);
  store64(request, writer);
  store64(request + 8, name);
  for (var i = 0; i < 48; i += 8) {
    store64(hints + i, 0);
  }
  store32(hints, _lookUpFlags);
  store32(hints + 4, switch (type) {
    0 => _afInet,
    1 => _afInet6,
    _ => 0,
  });
  store32(hints + 8, _streamSocket);
  store32(hints + 12, 6);
  final error = startNativeThread(_buffer, lookupEntry(), request);
  if (error != 0) {
    _freeBytes(name);
    _freeBytes(request);
    _closeFile(reader);
    _closeFile(writer);
    return Future.value(_response(_failure(error)));
  }
  final task = _LookupTask(reader);
  _Tasks._instance.add(task);
  return task.completer.future;
}

final class _LookupTask extends _Task {
  final int file;
  final completer = Completer<Object?>();
  final _found = <Object>[_successResponse];
  _LookupTask(this.file);

  bool advance() {
    final count = _receive(file, _buffer, _bufferBytes, 0);
    if (count < 0) {
      completer.complete(_response(_failure()));
    } else if (count == 4) {
      final code = load32Signed(_buffer);
      completer.complete(
        code == 0
            ? _found
            : [_osErrorResponse, code, _textAt(_lookUpErrorText(code))],
      );
    } else {
      final scope = count == 28 ? load32(_buffer + 24) : 0;
      if (_addressAt(_buffer) case (final type, final text, final raw, _)?) {
        _found.add([type, text, raw, scope]);
      }
      return false;
    }
    end();
    return true;
  }

  void end() => _closeFile(file);
}

/// The name of the host at [raw], as the IO service answers.
Object _lookUpName(Uint8List raw) {
  final (address, length) = _socketAddress(raw, 0);
  final host = _allocateBytes(1025);
  final code = _nameOf(address, length, host, 1025, 0, 0, _nameRequired);
  _freeBytes(address);
  final name = code == 0 ? _textAt(host) : null;
  _freeBytes(host);
  return name ?? [_osErrorResponse, code, _textAt(_lookUpErrorText(code))];
}

/// The addresses of the interfaces of [type], as the IO service answers.
Object _listInterfaces(int type) {
  final list = _allocateBytes(8);
  if (_interfaces(list) != 0) {
    _freeBytes(list);
    final error = _failure();
    return [_osErrorResponse, error.errorCode, error.message];
  }
  final first = load64(list), found = <Object>[_successResponse];
  _freeBytes(list);
  for (var at = first; at != 0; at = load64(at)) {
    final address = load64(at + 24), mask = load64(at + 32);
    if (address == 0) continue;
    final told = _addressAt(address);
    if (told == null || type != -1 && told.$1 != type) continue;
    final name = _textAt(load64(at + 8));
    final nameText = _cString(name);
    final index = _interfaceIndex(nameText);
    _freeBytes(nameText);
    var prefix = 0;
    if (mask != 0) {
      final isIPv4 = told.$1 == 0;
      for (final byte in _bytesAt(mask + (isIPv4 ? 4 : 8), isIPv4 ? 4 : 16)) {
        for (var bits = byte; bits != 0; bits &= bits - 1) {
          prefix++;
        }
      }
    }
    found.add([told.$1, told.$2, told.$3, name, index, prefix]);
  }
  _freeInterfaces(first);
  return found;
}

/// A path of a Unix domain socket as the system has it, which [_tooLong]
/// allows.
(int, int) _unixAddress(String path) {
  final bytes = utf8.encode(path);
  // An abstract name starts with a zero byte, and its length is its own.
  final abstract = _isAbstract(path);
  if (abstract) bytes[0] = 0;
  final address = _allocateBytes(112);
  for (var i = 0; i < 112; i += 4) {
    store32(address + i, 0);
  }
  _setFamily(address, _afUnix, 106);
  for (var i = 0; i < bytes.length; i++) {
    store8(address + 2 + i, bytes[i]);
  }
  return (address, abstract ? 2 + bytes.length : _unixLength);
}

/// Whether [path] names an abstract Unix domain socket, which has no file.
bool _isAbstract(String path) => _abstractUnix && path.startsWith('@');

/// What fails if one of [paths] is too long for a Unix domain socket, with the
/// zero byte that ends it.
OSError? _tooLong(List<String> paths) =>
    paths.any((path) => utf8.encode(path).length >= _unixLength - 2)
    ? const OSError(
        'The length of path exceeds the limit. Check out man 7 unix page',
      )
    : null;

/// The path in the Unix domain [address] of [length] bytes, which has none if
/// the peer did not bind, and starts with `@` if it is abstract.
String _unixPathAt(int address, int length) {
  final bytes = _bytesAt(address + 2, max(length - 2, 0));
  if (_abstractUnix && bytes.isNotEmpty && bytes[0] == 0) {
    return '@${utf8.decode(bytes.sublist(1))}';
  }
  final end = bytes.indexOf(0);
  return utf8.decode(end < 0 ? bytes : bytes.sublist(0, end));
}
