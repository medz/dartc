part of 'system.dart';

// Functions of Winsock, of the domain name system and of the network helper.

@Native<Int32 Function(Uint32, IntPtr)>(symbol: 'WSAStartup')
external int _startWinsock(int version, int to);

@Native<IntPtr Function(Int32, Int32, Int32, IntPtr, Uint32, Uint32)>(
  symbol: 'WSASocketW',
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
>(symbol: 'WSAIoctl')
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

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(symbol: 'ioctlsocket')
external int _setSocketMode(int socket, int code, int value);

@Native<Int32 Function(IntPtr, IntPtr, Int32)>(symbol: 'connect')
external int _connectSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, Int32)>(symbol: 'bind')
external int _bindSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'listen')
external int _listenSocket(int socket, int backlog);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(symbol: 'accept')
external int _acceptSocket(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(symbol: 'getsockname')
external int _socketName(int socket, int address, int size);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr)>(symbol: 'getpeername')
external int _peerName(int socket, int address, int size);

@Native<Int32 Function(IntPtr, Int32)>(symbol: 'shutdown')
external int _shutdownSocket(int socket, int how);

@Native<Int32 Function(IntPtr, Int32, Int32, IntPtr, Int32)>(
  symbol: 'setsockopt',
)
external int _setOption(int socket, int level, int option, int value, int size);

@Native<Int32 Function(IntPtr, Int32, Int32, IntPtr, IntPtr)>(
  symbol: 'getsockopt',
)
external int _getOption(int socket, int level, int option, int value, int size);

@Native<Int32 Function(IntPtr, IntPtr, Int32, Int32, IntPtr, Int32)>(
  symbol: 'sendto',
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
)
external int _receive(
  int socket,
  int to,
  int count,
  int flags,
  int address,
  int size,
);

@Native<Int32 Function(IntPtr)>(symbol: 'closesocket')
external int _closeSocket(int socket);

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(symbol: 'WSADuplicateSocketW')
external int _describeSocket(int socket, int process, int description);

@Native<Int32 Function(IntPtr, Uint32, Int32)>(symbol: 'WSAPoll')
external int _pollSockets(int entries, int count, int milliseconds);

@Native<
  Uint32 Function(IntPtr, Uint32, IntPtr, Uint32, Uint32, IntPtr, IntPtr)
>(symbol: 'ProcessSocketNotifications')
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
)
external int _queryNames(
  int name,
  int type,
  int options,
  int extra,
  int results,
  int reserved,
);

@Native<Void Function(IntPtr, Int32)>(symbol: 'DnsFree')
external void _freeNames(int data, int kind);

@Native<Uint32 Function(Uint32, Uint32, IntPtr, IntPtr, IntPtr)>(
  symbol: 'GetAdaptersAddresses',
)
external int _adapterAddresses(
  int family,
  int flags,
  int reserved,
  int to,
  int size,
);
