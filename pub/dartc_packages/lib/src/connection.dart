import 'dart:io';
import 'dart:typed_data';

import 'package:tls/system.dart';
import 'package:tls/tls.dart';

/// A connection on which this waits, so that nothing else is needed. Those who
/// want several at once open each in an isolate.
final class Connection._(final RawSynchronousSocket _socket) {
  new to(String host, int port)
    : this._(RawSynchronousSocket.connectSync(host, port));

  TlsClient? _side;
  final _buffer = Uint8List(1 << 16);

  void close() => _socket.closeSync();

  /// Goes on with TLS to [host], whom the system has to trust.
  Future<void> secure(String host) async {
    final side = _side = TlsClient(host: host);
    while (side.state != .open) {
      _flush(side);
      try {
        side.read();
        if (side.state == .judging) {
          final failure = await judgeAsSystem(side, now: DateTime.now());
          if (failure != null) {
            side.reject(failure);
            throw failure;
          }
          side.accept();
          continue;
        }
      } on TlsFailure catch (failure) {
        _flush(side);
        throw HandshakeException('$host: ${failure.message}');
      }
      _flush(side);
      if (side.state != .open) _receive(side);
    }
  }

  void _flush(TlsClient side) {
    if (side.takeOutput() case final bytes?) _socket.writeFromSync(bytes);
  }

  void _receive(TlsClient side) {
    final count = _socket.readIntoSync(_buffer);
    count == 0
        ? side.finish()
        : side.add(
            Uint8List.fromList(Uint8List.sublistView(_buffer, 0, count)),
          );
  }

  void send(Uint8List bytes) {
    final side = _side;
    if (side == null) return _socket.writeFromSync(bytes);
    for (var at = 0; at < bytes.length;) {
      at += side.write(Uint8List.sublistView(bytes, at));
    }
    _flush(side);
  }

  /// What came next, or null at the end.
  Future<Uint8List?> next() async {
    final side = _side;
    if (side == null) {
      final count = _socket.readIntoSync(_buffer);
      return count == 0
          ? null
          : Uint8List.fromList(Uint8List.sublistView(_buffer, 0, count));
    }
    while (true) {
      if (side.read() case final text?) return text;
      if (side.hasEnded) return null;
      _flush(side);
      _receive(side);
    }
  }
}
