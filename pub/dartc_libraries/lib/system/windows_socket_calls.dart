part of 'system.dart';

// Functions of Winsock, of the domain name system and of the network helper.

@Native<Int32 Function(Uint32, IntPtr)>(symbol: 'WSAStartup', isLeaf: true)
external int _startWinsock(int version, int to);

@Native<IntPtr Function(Int32, Int32, Int32, IntPtr, Uint32, Uint32)>(
  symbol: 'WSASocketW',
  isLeaf: true,
)
external int _newSocket(
  int family,
  int type,
  int protocol,
  int description,
  int group,
  int flags,
);

@Native<
  Int32 Function(
    IntPtr,
    Uint32,
    IntPtr,
    Uint32,
    IntPtr,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'WSAIoctl', isLeaf: true)
external int _controlSocket(
  int socket,
  int code,
  int input,
  int inputSize,
  int output,
  int outputSize,
  int done,
  int overlapped,
  int routine,
);

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(
  symbol: 'ioctlsocket',
  isLeaf: true,
)
external int _setSocketMode(int socket, int code, int value);

@Native<Int32 Function(IntPtr, IntPtr, Int32)>(symbol: 'connect', isLeaf: true)
external int _connectSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, Int32)>(symbol: 'bind', isLeaf: true)
external int _bindSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'listen', isLeaf: true)
external int _listenSocket(int socket, int backlog);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(symbol: 'accept', isLeaf: true)
external int _acceptSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'getsockname',
  isLeaf: true,
)
external int _socketName(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'getpeername',
  isLeaf: true,
)
external int _peerName(int socket, int address, int size);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'shutdown', isLeaf: true)
external int _shutdownSocket(int socket, int how);

@Native<Int32 Function(IntPtr, Int32, Int32, IntPtr, Int32)>(
  symbol: 'setsockopt',
  isLeaf: true,
)
external int _setOption(int socket, int level, int option, int value, int size);

@Native<Int32 Function(IntPtr, Int32, Int32, IntPtr, IntPtr)>(
  symbol: 'getsockopt',
  isLeaf: true,
)
external int _getOption(int socket, int level, int option, int value, int size);

@Native<Int32 Function(IntPtr, IntPtr, Int32, Int32, IntPtr, Int32)>(
  symbol: 'sendto',
  isLeaf: true,
)
external int _send(
  int socket,
  int from,
  int count,
  int flags,
  int address,
  int size,
);

@Native<Int32 Function(IntPtr, IntPtr, Int32, Int32, IntPtr, IntPtr)>(
  symbol: 'recvfrom',
  isLeaf: true,
)
external int _receive(
  int socket,
  int to,
  int count,
  int flags,
  int address,
  int size,
);

@Native<Int32 Function(IntPtr)>(symbol: 'closesocket', isLeaf: true)
external int _closeSocket(int socket);

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(
  symbol: 'WSADuplicateSocketW',
  isLeaf: true,
)
external int _describeSocket(int socket, int process, int description);

@Native<Int32 Function(IntPtr, Uint32, Int32)>(symbol: 'WSAPoll', isLeaf: true)
external int _pollSockets(int entries, int count, int milliseconds);

@Native<
  Uint32 Function(IntPtr, Uint32, IntPtr, Uint32, Uint32, IntPtr, IntPtr)
>(symbol: 'ProcessSocketNotifications', isLeaf: true)
external int _registerSockets(
  int port,
  int count,
  int registrations,
  int milliseconds,
  int most,
  int events,
  int received,
);

@Native<Int32 Function(IntPtr, Uint16, Uint32, IntPtr, IntPtr, IntPtr)>(
  symbol: 'DnsQuery_W',
  isLeaf: true,
)
external int _queryNames(
  int name,
  int type,
  int options,
  int extra,
  int results,
  int reserved,
);

@Native<Void Function(IntPtr, Int32)>(symbol: 'DnsFree', isLeaf: true)
external void _freeNames(int data, int kind);

@Native<Uint32 Function(Uint32, Uint32, IntPtr, IntPtr, IntPtr)>(
  symbol: 'GetAdaptersAddresses',
  isLeaf: true,
)
external int _adapterAddresses(
  int family,
  int flags,
  int reserved,
  int to,
  int size,
);
