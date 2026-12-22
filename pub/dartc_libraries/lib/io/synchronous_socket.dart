part of 'io.dart';

/// A connection on which every operation waits.
abstract interface class RawSynchronousSocket() {
  /// Connects to [host], a name or an [InternetAddress].
  external static RawSynchronousSocket connectSync(host, int port);

  /// How many bytes can be read without a wait.
  int available();
  void closeSync();

  /// Reads to [buffer] from [start] to [end] and gives the number of bytes.
  int readIntoSync(List<int> buffer, [int start = 0, int? end]);

  /// Waits for up to [bytes] bytes.
  List<int>? readSync(int bytes);
  void shutdown(SocketDirection direction);
  void writeFromSync(List<int> buffer, [int start = 0, int? end]);

  int get port;
  int get remotePort;
  InternetAddress get address;
  InternetAddress get remoteAddress;
}
