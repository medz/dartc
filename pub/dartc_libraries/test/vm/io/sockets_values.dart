import 'dart:io';
import 'dart:typed_data';

/// What the documentation comments of dart:io say about the options of a socket
/// and about what it leaves in the file system.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  await levels();
  await interfaces();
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
