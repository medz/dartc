part of 'io.dart';

/// A message with where it comes from.
final class Datagram(
  var Uint8List data,
  var InternetAddress address,
  var int port,
);

abstract interface class RawDatagramSocket() extends Stream<RawSocketEvent> {
  abstract bool readEventsEnabled;
  abstract bool writeEventsEnabled;
  abstract bool multicastLoopback;
  abstract int multicastHops;
  @Deprecated(
    'This property is not implemented. Use getRawOption and '
    'setRawOption instead.',
  )
  abstract NetworkInterface? multicastInterface;
  abstract bool broadcastEnabled;
  external static Future<RawDatagramSocket> bind(
    host,
    int port, {
    bool reuseAddress = true,
    bool reusePort = false,
    int ttl = 1,
  });
  int get port;
  InternetAddress get address;
  void close();
  int send(List<int> buffer, InternetAddress address, int port);
  Datagram? receive();
  void joinMulticast(InternetAddress group, [NetworkInterface? interface]);
  void leaveMulticast(InternetAddress group, [NetworkInterface? interface]);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);
}

abstract interface class ResourceHandle {
  external factory fromFile(RandomAccessFile file);
  external factory fromSocket(Socket socket);
  external factory fromRawSocket(RawSocket socket);
  external factory fromRawDatagramSocket(RawDatagramSocket socket);
  external factory fromStdin(Stdin stdin);
  external factory fromStdout(Stdout stdout);
  external factory fromReadPipe(ReadPipe pipe);
  external factory fromWritePipe(WritePipe pipe);
  RandomAccessFile toFile();
  Socket toSocket();
  RawSocket toRawSocket();
  RawDatagramSocket toRawDatagramSocket();
  ReadPipe toReadPipe();
  WritePipe toWritePipe();
}

abstract interface class SocketControlMessage {
  external factory fromHandles(List<ResourceHandle> handles);
  List<ResourceHandle> extractHandles();
  int get level;
  int get type;
  Uint8List get data;
}

/// Data that a socket got together with control messages.
final class SocketMessage(
  final Uint8List data,
  final List<SocketControlMessage> controlMessages,
);
