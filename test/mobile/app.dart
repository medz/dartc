import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:dartc/interop.dart';

typedef Step = Int64 Function(Int64);

void _tell(String text, Pointer<Uint8> to) {
  for (final (i, unit) in '$text\x00'.codeUnits.indexed) {
    to[i] = unit;
  }
}

/// Writes what the program knows about its system to [to].
@Export<Void Function(Pointer<Uint8>)>()
void describe(Pointer<Uint8> to) => _tell(
  '${Platform.operatingSystem} ${Abi.current()} ${sizeOf<Long>()} '
  '${Platform.isIOS} ${Platform.isAndroid} '
  '${Platform.isMacOS} ${Platform.isLinux}',
  to,
);

@Export<Int64 Function(Int64)>()
int triple(int n) => [n, n, n].fold(0, (sum, x) => sum + x);

/// Calls [host] of the app, which calls [triple] before it returns.
@Export<Int64 Function(Pointer<NativeFunction<Step>>, Int64)>()
int relay(Pointer<NativeFunction<Step>> host, int n) {
  final kept = [n];
  return host.asFunction<int Function(int)>()(n) + kept.single;
}

/// Writes [lines] to a file in the directory that the system gives, and reads
/// it back.
@Export<Int64 Function(Int64)>()
int store(int lines) {
  final directory = Directory.systemTemp.createTempSync('dartc-');
  try {
    final file = File('${directory.path}/lines')
      ..writeAsStringSync('line\n' * lines);
    try {
      File('${directory.path}/none').readAsBytesSync();
    } on FileSystemException {
      return file.readAsLinesSync().length;
    }
    return -1;
  } finally {
    directory.deleteSync(recursive: true);
  }
}

/// Tells whether the system knows an address of this machine, and whether a
/// secure connection to a [port] where nothing listens fails.
@Export<Void Function(Int32, Pointer<Bool>, Pointer<Bool>)>()
void reach(int port, Pointer<Bool> isKnown, Pointer<Bool> fails) {
  InternetAddress.lookup('localhost')
      .then((found) => isKnown.value = found.every((a) => a.isLoopback));
  SecureSocket.connect('localhost', port).then(
    (socket) => socket.destroy(),
    onError: (Object error) => fails.value = error is IOException,
  );
}

/// Tells whether the certificate of the server at [port], which nobody signed,
/// is not trusted, and whether that server can be read all the same.
@Export<Void Function(Int32, Pointer<Bool>, Pointer<Bool>)>()
void secure(int port, Pointer<Bool> isRefused, Pointer<Bool> isRead) {
  SecureSocket.connect('localhost', port).then(
    (socket) => socket.destroy(),
    onError: (Object error) => isRefused.value = error is CertificateException,
  );
  SecureSocket.connect('localhost', port, onBadCertificate: (_) => true)
      .then((socket) async => await utf8.decodeStream(socket) == 'secret')
      .then((isRight) => isRead.value = isRight);
}

int _walk(int n, int acc) {
  if (n < 1) return acc;
  return _walk(n - 1, acc * 31 + n);
}

double _root(int n, double x) => _walk(n, 0) == 0 ? sqrt(0) : sqrt(x);

/// Two calls of which neither needs the other.
@Export<Double Function(Int64)>()
double independent(int n) {
  final a = _root(n, 81);
  final b = _root(n + 1, 16);
  return a + b;
}

/// Two calls of which the second needs the first.
@Export<Double Function(Int64)>()
double dependent(int n) => _root(n + 1, _root(n, 81));
