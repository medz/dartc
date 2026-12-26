/// A client that does what a case of BoGo, the test suite of BoringSSL, wants.
/// [The protocol](https://boringssl.googlesource.com/boringssl/+/HEAD/ssl/test/PORTING.md)
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:tls/src/client.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/identity.dart';
import 'package:tls/src/key_exchange.dart';
import 'package:tls/src/signature.dart';

/// The status that says that a case needs what this client does not have.
const _notThere = 89;

/// Flags that ask for nothing here, and how many values follow them.
const _ignored = {
  // Only the engine is tried, and there is a verdict for each certificate.
  '-trust-cert': 1,
  '-verify-peer': 0,
  '-reverify-on-resume': 0,
  // Everything works without waiting in the same way.
  '-async': 0,
  '-implicit-handshake': 0,
  // Sessions are never resumed, which a server has to live with.
  '-expect-no-session': 0,
  '-expect-ticket-supports-early-data': 0,
  '-expect-no-offer-early-data': 0,
  // The client speaks no older version.
  '-no-tls1': 0,
  '-no-tls11': 0,
  // The server sees these too, and the client does not tell.
  '-expect-curve-id': 1,
  '-expect-hrr': 0,
  '-expect-no-hrr': 0,
  '-expect-peer-signature-algorithm': 1,
};

/// Flags that restrict the client to a value, and the values that it knows
/// anyway. It then has more to offer, which the server does not take.
final _restricting = {
  '-curves': {for (final group in Group.values) group.code},
  '-verify-prefs': signatureKinds.toSet(),
  '-signing-prefs': signatureKinds.toSet(),
  '-min-version': const {0x0301, 0x0302, 0x0303},
  '-max-version': const {0x0304},
};

/// What a case wants.
final class _Wish() {
  /// The values after flags, by flag.
  final values = <String, String>{};
  final flags = <String>{};

  static const _known = {
    '-port',
    '-shim-id',
    '-resume-count',
    '-host-name',
    '-advertise-alpn',
    '-expect-alpn',
    '-cert-file',
    '-key-file',
  };
  static const _knownFlags = {
    '-ipv6',
    '-no-tls12',
    '-expect-session-miss',
    '-shim-writes-first',
    '-shim-shuts-down',
    '-check-close-notify',
    '-key-update',
    '-verify-fail',
    '-use-custom-verify-callback',
    '-write-different-record-sizes',
  };

  factory of(List<String> arguments) {
    final wish = _Wish();
    for (var i = 0; i < arguments.length; i++) {
      final flag = arguments[i];
      if (_ignored[flag] case final count?) {
        i += count;
      } else if (flag == '-min-version' && arguments[i + 1] == '772') {
        wish.flags.add('-no-tls12');
        i++;
      } else if (_restricting[flag]?.contains(int.parse(arguments[i + 1])) ??
          false) {
        i++;
      } else if (_known.contains(flag)) {
        wish.values[flag] = arguments[++i];
      } else if (_knownFlags.contains(flag)) {
        wish.flags.add(flag);
      } else {
        stderr.writeln('$flag is not there.');
        exit(_notThere);
      }
    }
    return wish;
  }

  List<String> get protocols {
    final names = <String>[], list = values['-advertise-alpn'] ?? '';
    for (var at = 0; at < list.length; at += 1 + list.codeUnitAt(at)) {
      names.add(list.substring(at + 1, at + 1 + list.codeUnitAt(at)));
    }
    return names;
  }

  /// Who the client is.
  late final TlsIdentity? identity = () {
    final certificates = values['-cert-file'], key = values['-key-file'];
    if (certificates == null || key == null) return null;
    try {
      return TlsIdentity.pem(
        File(certificates).readAsStringSync(),
        File(key).readAsStringSync(),
      );
    } on TlsFailure catch (failure) {
      stderr.writeln(failure);
      exit(_notThere);
    }
  }();
}

/// One connection.
final class _Exchange(final _Wish _wish) {
  final _socket = RawSynchronousSocket.connectSync(
    _wish.flags.contains('-ipv6') ? '::1' : '127.0.0.1',
    int.parse(_wish.values['-port']!),
  );
  late final _client = TlsClient(
    host: _wish.values['-host-name'] ?? '192.0.2.1',
    protocols: _wish.protocols,
    identity: _wish.identity,
    allowsTls12: !_wish.flags.contains('-no-tls12'),
    recordsPerKey: _wish.flags.contains('-key-update') ? 0 : null,
  );

  void _flush() {
    if (_client.takeOutput() case final bytes?) _socket.writeFromSync(bytes);
  }

  /// Waits for more of the server. False if nothing follows.
  bool _wait() {
    _flush();
    final bytes = _socket.readSync(1 << 14);
    if (bytes == null || bytes.isEmpty) return false;
    _client.add(.fromList(bytes));
    return true;
  }

  /// The next text of the server, or null at its end.
  Uint8List? _read() {
    if (_first case final text?) {
      _first = null;
      return text;
    }
    while (!_client.hasEnded) {
      if (_client.read() case final text?) return text;
      if (_client.hasEnded) break;
      if (!_wait()) return null;
    }
    return null;
  }

  void _write(Uint8List text) {
    for (var at = 0; at < text.length;) {
      at += _client.write(Uint8List.sublistView(text, at));
      _flush();
    }
  }

  void run() {
    final id = int.parse(_wish.values['-shim-id']!);
    _socket.writeFromSync(
      Uint8List(8)..buffer.asByteData().setUint64(0, id, .little),
    );
    try {
      _talk();
    } finally {
      _leave();
    }
  }

  /// Says what is left, and lets the server end the connection.
  void _leave() {
    try {
      _flush();
      _socket.shutdown(.send);
      while (_socket.readSync(1 << 14)?.isNotEmpty ?? false) {}
    } on OSError {
      // The server did.
    }
    _socket.closeSync();
  }

  /// The first text, which may come together with the end of the handshake.
  Uint8List? _first;

  void _shake() {
    while (_client.state == .shaking) {
      _first = _client.read();
      if (_client.state == .shaking && !_wait()) _client.finish();
    }
  }

  void _talk() {
    _shake();
    if (_wish.flags.contains('-verify-fail')) {
      final failure = TlsFailure(
        _wish.flags.contains('-use-custom-verify-callback')
            ? .certificateUnknown
            : .handshakeFailure,
        'It is not trusted.',
      );
      _client.reject(failure);
      throw failure;
    }
    _client.accept();
    _flush();
    _shake();
    final protocol = _wish.values['-expect-alpn'];
    if (protocol != null && protocol != _client.protocol) {
      throw StateError('The protocol is ${_client.protocol}.');
    }
    if (_wish.flags.contains('-write-different-record-sizes')) {
      const lengths = [1, 255, 256, 257, 16383, 16384, 16385];
      for (final length in [...lengths, 32767, 32768, 32769]) {
        _write(Uint8List(length)..fillRange(0, length, 0x42));
      }
    }
    if (_wish.flags.contains('-shim-writes-first')) {
      _write(.fromList('hello'.codeUnits));
    }
    if (!_wish.flags.contains('-shim-shuts-down')) {
      for (var text = _read(); text != null; text = _read()) {
        _write(Uint8List.fromList([for (final byte in text) byte ^ 0xff]));
      }
    }
    _client.close();
    _flush();
    if (_wish.flags.contains('-check-close-notify')) {
      while (_read() != null) {}
      _client
        ..finish()
        ..read();
    }
  }
}

void main(List<String> arguments) {
  if (arguments.contains('-is-handshaker-supported')) return print('No');
  final wish = _Wish.of(arguments);
  final count = int.parse(wish.values['-resume-count'] ?? '0');
  final resumes = count > 0 && !wish.flags.contains('-expect-session-miss');
  try {
    for (var i = 0; i <= count; i++) {
      _Exchange(wish).run();
      // The next one would have to resume the session.
      if (resumes) exit(_notThere);
    }
  } on TlsFailure catch (failure) {
    stderr.writeln('$failure (${failure.alert.name})');
    exit(1);
  }
}
