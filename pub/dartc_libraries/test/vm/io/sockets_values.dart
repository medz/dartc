import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// What the documentation comments of dart:io say about the options of a socket
/// and about what it leaves in the file system.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await levels();
  await interfaces();
  await sourcePorts();
  await sharedServers();
  await numbers();
  await mapped();
  await files();
  exitCode = 0;
}

Future<void> levels() async {
  final socket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  // SO_TYPE, which is SOCK_DGRAM.
  final type = RawSocketOption(
    RawSocketOption.levelSocket,
    Platform.isLinux ? 3 : 0x1008,
    Uint8List(4),
  );
  socket.getRawOption(type);
  assert(ByteData.sublistView(type.value).getInt32(0, Endian.host) == 2);
  // ignore: deprecated_member_use
  assert(socket.multicastInterface == null);
  socket.close();
}

/// A host may lack IPv6.
Future<void> interfaces() async {
  final all = await NetworkInterface.list(includeLoopback: true);
  for (final interface in all) {
    for (final InterfaceAddress address in interface.addresses) {
      final bits = address.rawAddress.length * 8;
      assert(address.prefixLength >= 0 && address.prefixLength <= bits);
      if (address == InternetAddress.loopbackIPv4) {
        assert(address.prefixLength == 8);
      }
      if (address.type != InternetAddressType.IPv6) continue;
      assert(address.broadcast == null);
      if (address != InternetAddress.loopbackIPv6) continue;
      assert(address.prefixLength == 128);
      final socket = await RawDatagramSocket.bind(address, 0);
      RawSocketOption option(int value) => .fromInt(
        RawSocketOption.levelIPv6,
        RawSocketOption.IPv6MulticastInterface,
        value,
      );
      socket.setRawOption(option(interface.index));
      final read = option(0);
      socket.getRawOption(read);
      assert('${read.value}' == '${option(interface.index).value}');
      assert(socket.address == address);
      socket.send([1, 2], address, socket.port);
      await socket.firstWhere((event) => event == .read);
      assert('${socket.receive()?.data}' == '[1, 2]');
      socket.close();
    }
  }
}

/// The loopback address of each kind that the host has.
Future<List<InternetAddress>> loopbacks() async {
  final all = await NetworkInterface.list(includeLoopback: true);
  final own = [for (final interface in all) ...interface.addresses];
  return [
    for (final host in [
      InternetAddress.loopbackIPv4,
      InternetAddress.loopbackIPv6,
    ])
      if (own.contains(host)) host,
  ];
}

/// The local port can be chosen for each kind of address.
Future<void> sourcePorts() async {
  for (final host in await loopbacks()) {
    final server = await ServerSocket.bind(host, 0);
    server.listen((socket) => socket.destroy());
    final (socket, port) = await connectFromFree(host, server.port);
    assert(socket.port == port && socket.address == host);
    socket.destroy();
    await server.close();
  }
}

/// Connects from a port that was free, which another program can take first.
Future<(Socket, int)> connectFromFree(InternetAddress host, int to) async {
  for (var left = 9; ; left--) {
    final free = await ServerSocket.bind(host, 0);
    final port = free.port;
    await free.close();
    try {
      return (await Socket.connect(host, to, sourcePort: port), port);
    } on SocketException {
      if (left == 0) rethrow;
    }
  }
}

/// Servers of one port share its connections, but until the other one listens,
/// the first gets all.
Future<void> sharedServers() async {
  final loopback = InternetAddress.loopbackIPv4;
  final first = await ServerSocket.bind(loopback, 0, shared: true);
  final second = await ServerSocket.bind(loopback, first.port, shared: true);
  final counts = [0, 0];
  final all = Completer<void>();
  void count(int index, Socket socket) {
    counts[index]++;
    socket.destroy();
    if (counts[0] + counts[1] == 20) all.complete();
  }

  first.listen((socket) => count(0, socket));
  second.listen((socket) => count(1, socket));
  for (var i = 0; i < 20; i++) {
    (await Socket.connect(loopback, first.port)).destroy();
  }
  await all.future;
  await first.close();
  await second.close();

  for (final host in await loopbacks()) {
    for (final v6Only in [false, true]) {
      Future<ServerSocket> bind(int port) =>
          ServerSocket.bind(host, port, v6Only: v6Only, shared: true);
      final first = await bind(0);
      final second = await bind(first.port);
      final sockets = first.take(8).toList();
      for (var i = 0; i < 8; i++) {
        (await Socket.connect(host, first.port)).destroy();
      }
      for (final socket in await sockets) {
        socket.destroy();
      }
      await second.close();
    }
  }
}

/// What ends in a number is no name, so that no server is asked. Its answer
/// would take longer.
Future<void> numbers() async {
  for (final text in [
    '0177.0.0.1',
    '127.1',
    '2130706433',
    '0x7f.1.',
    '1.0XA',
  ]) {
    final watch = Stopwatch()..start();
    try {
      await InternetAddress.lookup(text);
      assert(false, text);
    } on SocketException {
      assert(watch.elapsedMilliseconds < 100);
    }
  }
}

/// An address of IPv4 that a socket for IPv6 meets keeps its own form at the
/// end, as RFC 5952 recommends.
Future<void> mapped() async {
  InternetAddress read(String text) =>
      .fromRawAddress(InternetAddress(text).rawAddress);

  final address = read('::ffff:7f00:1');
  assert(address.address == '::ffff:127.0.0.1');
  assert(address.host == address.address && '$address'.contains('127.0.0.1'));
  assert(address.type == .IPv6 && address == InternetAddress('::ffff:7f00:1'));
  for (final text in ['::1:7f00:1', '::ffff:0:7f00:1', '::fffe:7f00:1']) {
    assert(read(text).address == text);
  }

  if (!(await loopbacks()).contains(InternetAddress.loopbackIPv6)) return;
  final server = await ServerSocket.bind(InternetAddress.anyIPv6, 0);
  final client = await Socket.connect('127.0.0.1', server.port);
  final accepted = await server.first;
  assert(accepted.remoteAddress.address == '::ffff:127.0.0.1');
  assert(accepted.address.address == '::ffff:127.0.0.1');
  client.destroy();
  accepted.destroy();
}

Future<void> files() async {
  // The path of a socket is short on some systems.
  final path = '${Directory.systemTemp.path}/s$pid';
  final host = InternetAddress(path, type: InternetAddressType.unix);
  final server = await ServerSocket.bind(host, 0);
  if (!Platform.isWindows) {
    assert(FileSystemEntity.typeSync(path) == .unixDomainSock);
    assert(await FileSystemEntity.type(path) == .unixDomainSock);
  }
  await server.close();
  if (File(path).existsSync()) File(path).deleteSync();
}
