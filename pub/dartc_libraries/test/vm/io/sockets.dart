import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_libraries/system/system.dart' as system;

/// What the documentation comments of dart:io say about addresses, names,
/// connections and messages.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  addresses();
  await names();
  await interfaces();
  await conversation();
  await halfClose();
  await large();
  await rawEvents();
  await failures();
  await servers();
  await datagrams();
  await multicast();
  await options();
  await handles();
  await waiting();
  final before = openFiles();
  for (var i = 0; i < 3; i++) {
    await conversation();
    await failures();
    await datagrams();
  }
  assert(openFiles() <= before);
  exitCode = 0;
}

/// Windows does not list what a process has open.
int openFiles() =>
    Platform.isWindows ? 0 : Directory('/dev/fd').listSync().length;

Future<bool> fails<T>(FutureOr<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

void addresses() {
  final ipv4 = InternetAddress('127.0.0.1');
  assert(ipv4 == InternetAddress.loopbackIPv4 && ipv4.isLoopback);
  assert(ipv4.type == InternetAddressType.IPv4 && ipv4.host == '127.0.0.1');
  assert('${ipv4.rawAddress}' == '[127, 0, 0, 1]');
  final ipv6 = InternetAddress('2001:0db8:0:0:1:0:0:1');
  assert(ipv6.rawAddress.length == 16);
  // The bytes are the address. How it was written is not.
  final raw = InternetAddress.fromRawAddress(ipv6.rawAddress);
  assert(raw == ipv6 && raw.address == '2001:db8::1:0:0:1');
  assert(InternetAddress('::').address == '::');
  // No static type tells which address is meant.
  dynamic any = ipv4;
  assert(any.address == '127.0.0.1' && any.host == any.address);
  final long = InternetAddress('1:0:2:3:4:5:6:7').rawAddress;
  assert(InternetAddress.fromRawAddress(long).address == '1:0:2:3:4:5:6:7');
  assert(InternetAddress('fe80::1').isLinkLocal);
  assert(InternetAddress('224.0.0.1').isMulticast);
  assert(InternetAddress('ff02::1').isMulticast);
  final path = InternetAddress('/tmp/x', type: InternetAddressType.unix);
  assert(path.address == '/tmp/x' && path.rawAddress.length == 6);
  for (final text in ['', '1.2.3', '1.2.3.256', 'localhost', '1::2::3']) {
    assert(InternetAddress.tryParse(text) == null);
  }
}

/// A server of names that knows a few, and cuts answers that are too long.
Future<(RawDatagramSocket, ServerSocket)> nameServer() async {
  final loopback = InternetAddress.loopbackIPv4;
  final connections = await ServerSocket.bind(loopback, 0);
  final packets = await RawDatagramSocket.bind(loopback, connections.port);
  Uint8List answer(Uint8List question, {required bool cuts}) {
    final end = question.indexOf(0, 12) + 5;
    final name = ascii.decode(
      question.sublist(13, end - 5),
      allowInvalid: true,
    );
    final type = question[end - 3];
    final records = <List<int>>[
      if (name.startsWith('one') && type == 1) [10, 0, 0, 1],
      if (name.startsWith('many') && type == 1)
        for (var i = 0; i < 40; i++) [10, 0, 1, i],
      if (type == 12) [3, ...ascii.encode('far'), 0xc0, 12],
    ];
    final isCut = cuts && records.length > 20;
    return Uint8List.fromList([
      ...question.sublist(0, 2),
      isCut ? 0x82 : 0x80,
      name.startsWith('none') ? 3 : 0,
      0, 1, 0, isCut ? 0 : records.length, 0, 0, 0, 0, //
      ...question.sublist(12, end),
      if (!isCut)
        for (final record in records) ...[
          0xc0, 12, 0, type, 0, 1, 0, 0, 0, 9, 0, record.length, //
          ...record,
        ],
    ]);
  }

  packets.listen((event) {
    if (event != RawSocketEvent.read) return;
    final question = packets.receive();
    if (question == null) return;
    // An answer to another question must not count.
    final wrong = answer(question.data, cuts: true)..[0] ^= 1;
    packets.send(wrong, question.address, question.port);
    packets.send(
      answer(question.data, cuts: true),
      question.address,
      question.port,
    );
  });
  connections.listen((socket) async {
    final question = await socket.first;
    final data = answer(question.sublist(2), cuts: false);
    socket.add([data.length >> 8]);
    await socket.flush();
    socket.add([data.length & 0xff, ...data]);
    await socket.close();
    socket.destroy();
  });
  return (packets, connections);
}

Future<void> names() async {
  final local = await InternetAddress.lookup('localhost');
  assert(local.isNotEmpty && local.every((address) => address.isLoopback));
  assert(local.first.host == 'localhost');
  assert((await InternetAddress.lookup('127.0.0.1')).single.isLoopback);
  assert(await fails<SocketException>(() => InternetAddress.lookup('')));

  final (packets, connections) = await nameServer();
  final server = system.parseAddress('127.0.0.1', port: packets.port)!;
  Future<system.NameQuery> ask(String name, int type) async {
    final query = system.NameQuery.toServers([server], name, type);
    for (var left = 500; left > 0 && !query.isOver; left--) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (!query.isOver) query.proceed();
    }
    return query;
  }

  final one = await ask('one.test', system.NameRecord.ipv4);
  assert(one.addresses.single.address.getUint8(0) == 10 && one.failure == null);
  final many = await ask('many.test', system.NameRecord.ipv4);
  assert(many.addresses.length == 40);
  final far = await ask('1.0.0.10.in-addr.arpa', system.NameRecord.pointer);
  assert(far.name == 'far.1.0.0.10.in-addr.arpa');
  final none = await ask('none.test', system.NameRecord.ipv4);
  assert(none.addresses.isEmpty && none.failure != null);
  packets.close();
  await connections.close();
}

Future<void> interfaces() async {
  final all = await NetworkInterface.list(includeLoopback: true);
  final loopback = [
    for (final interface in all)
      for (final address in interface.addresses)
        if (address == InternetAddress.loopbackIPv4) address,
  ];
  assert(loopback.single.prefixLength == 8);
  assert(loopback.single.broadcast!.address == '127.255.255.255');
  final others = await NetworkInterface.list(type: InternetAddressType.IPv4);
  assert(others.every((one) => one.addresses.every((a) => !a.isLoopback)));
}

Future<void> conversation() async {
  for (final host in [
    InternetAddress.loopbackIPv4,
    InternetAddress.loopbackIPv6,
    if (!Platform.isWindows)
      InternetAddress(
        '${Directory.systemTemp.path}/s$pid',
        type: InternetAddressType.unix,
      ),
  ]) {
    final server = await ServerSocket.bind(host, 0);
    server.listen(
      (socket) => socket.addStream(socket).then((_) => socket.close()),
    );
    final socket = await Socket.connect(host, server.port);
    assert(socket.remotePort == server.port);
    if (host.type != InternetAddressType.unix) {
      assert(socket.remoteAddress == host && socket.port != 0);
      assert(socket.setOption(SocketOption.tcpNoDelay, true));
    }
    socket.write('hello');
    await socket.flush();
    socket
      ..writeln()
      ..add([300]);
    unawaited(socket.close());
    final echo = [await for (final part in socket) ...part];
    assert('$echo' == '${[...utf8.encode('hello\n'), 44]}');
    await socket.done;
    await server.close();
    if (host.type == InternetAddressType.unix) File(host.address).deleteSync();
  }
}

/// One direction ends before the other one says anything.
Future<void> halfClose() async {
  final server = await ServerSocket.bind('localhost', 0);
  final answered = server.first.then((socket) async {
    final question = await utf8.decodeStream(socket);
    socket.write('$question?');
    await socket.close();
  });
  final socket = await Socket.connect('localhost', server.port);
  socket.write('really');
  await socket.close();
  assert(await utf8.decodeStream(socket) == 'really?');
  await answered;
}

/// More than the system takes at once, to a reader that pauses.
Future<void> large() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final data = Uint8List(5000000);
  for (var i = 0; i < data.length; i++) {
    data[i] = i * 7 ^ i >> 9;
  }
  final sent = server.first.then((socket) async {
    socket.add(data);
    await socket.close();
  });
  final socket = await Socket.connect(server.address, server.port);
  var at = 0;
  await for (final part in socket) {
    for (final byte in part) {
      assert(byte == data[at++]);
    }
    if (at % 5 == 0) await Future<void>.delayed(Duration.zero);
  }
  assert(at == data.length);
  await sent;
}

Future<void> rawEvents() async {
  final server = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final accepted = server.first;
  final client = await RawSocket.connect(server.address, server.port);
  final other = await accepted;
  final events = <RawSocketEvent>[];
  final written = Completer<void>();
  final done = Completer<void>();
  other.listen((event) {
    events.add(event);
    if (event == RawSocketEvent.write) written.complete();
    if (event == RawSocketEvent.read) {
      assert(other.available() > 0);
      // What is left comes with another event.
      assert(other.read(2)!.length <= 2);
    }
  }, onDone: done.complete);
  await written.future;
  assert(client.write([0, 1, 2, 3, 4, 5], 1) == 5);
  client.shutdown(SocketDirection.send);
  while (!events.contains(RawSocketEvent.readClosed)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  assert(other.read() == null);
  other.shutdown(SocketDirection.send);
  await done.future;
  assert(events.where((event) => event == RawSocketEvent.read).length == 3);
  assert(events.first == RawSocketEvent.write);
  assert(events.last == RawSocketEvent.closed);
  assert(await other.close() == other);
  assert(await fails<SocketException>(() => other.port));
  await client.close();
}

Future<void> failures() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  assert(
    await fails<SocketException>(
      () => ServerSocket.bind(InternetAddress.loopbackIPv4, port),
    ),
  );
  await server.close();
  try {
    await Socket.connect('127.0.0.1', port);
    assert(false);
  } on SocketException catch (error) {
    assert(error.port == port && error.osError!.errorCode > 0);
  }
  assert(await fails<ArgumentError>(() => Socket.connect('127.0.0.1', 70000)));

  // A server that takes nobody, so that connections wait from some number on.
  final busy = await RawServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
    backlog: 1,
  );
  final task = await Socket.startConnect(busy.address, busy.port);
  task.cancel();
  assert(await fails<SocketException>(() => task.socket));
  final waiting = <Socket>[];
  Object? failure;
  while (failure == null) {
    try {
      waiting.add(
        await Socket.connect(
          busy.address,
          busy.port,
          timeout: const Duration(milliseconds: 50),
        ),
      );
    } on SocketException catch (error) {
      failure = error;
    }
  }
  for (final socket in waiting) {
    socket.destroy();
  }
  await busy.close();

  // The other side goes away with data that it did not read.
  final next = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final gone = next.first.then((socket) => socket.destroy());
  final socket = await Socket.connect(next.address, next.port);
  await gone;
  final failed = fails<SocketException>(() async {
    while (true) {
      socket.add(Uint8List(1000));
      await socket.flush();
      await Future<void>.delayed(Duration.zero);
    }
  });
  assert(await fails<SocketException>(() => socket.done));
  assert(await failed);
  socket.destroy();
  assert(await fails<UnsupportedError>(() => socket.addError('')));
  assert(await fails<SocketException>(() => socket.port));
}

Future<void> servers() async {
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

  // Until the other one listens, the first gets every connection.
  for (final v6Only in [false, true]) {
    final host = InternetAddress.loopbackIPv6;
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

  // A socket for all addresses of IPv6 takes those of IPv4 as well.
  final both = await ServerSocket.bind(InternetAddress.anyIPv6, 0);
  (await Socket.connect('127.0.0.1', both.port)).destroy();
  await both.close();
  final one = await ServerSocket.bind(InternetAddress.anyIPv6, 0, v6Only: true);
  assert(
    await fails<SocketException>(() => Socket.connect('127.0.0.1', one.port)),
  );
  await one.close();
}

Future<void> datagrams() async {
  final loopback = InternetAddress.loopbackIPv4;
  final one = await RawDatagramSocket.bind(loopback, 0);
  final two = await RawDatagramSocket.bind(loopback, 0);
  // All that take messages at one address have to reuse it.
  (await RawDatagramSocket.bind(loopback, two.port)).close();
  assert(
    await fails<SocketException>(
      () => RawDatagramSocket.bind(loopback, two.port, reuseAddress: false),
    ),
  );
  final received = Completer<Datagram>();
  two.listen((event) {
    if (event != RawSocketEvent.read) return;
    received.complete(two.receive());
    assert(two.receive() == null);
  });
  assert(one.send([1, 2, 3], loopback, two.port) == 3);
  final message = await received.future;
  assert('${message.data}' == '[1, 2, 3]');
  assert(message.address == loopback && message.port == one.port);

  assert(!one.broadcastEnabled && one.multicastLoopback);
  assert(one.multicastHops == 1);
  one
    ..broadcastEnabled = true
    ..multicastHops = 3
    ..multicastLoopback = false;
  assert(one.broadcastEnabled && one.multicastHops == 3);
  assert(!one.multicastLoopback);
  // Larger than any message can be.
  final failed = Completer<void>();
  one.listen(null, onError: (Object _) => failed.complete());
  assert(one.send(Uint8List(70000), loopback, two.port) == 0);
  await failed.future;
  one.close();
  two.close();
}

/// The members of a group get what is sent to it.
Future<void> multicast() async {
  final group = InternetAddress('239.1.2.3');
  final all = await NetworkInterface.list(includeLoopback: true);
  final loopback = all.singleWhere(
    (one) => one.addresses.contains(InternetAddress.loopbackIPv4),
  );
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket
    ..joinMulticast(group, loopback)
    ..setRawOption(
      RawSocketOption(
        RawSocketOption.levelIPv4,
        RawSocketOption.IPv4MulticastInterface,
        InternetAddress.loopbackIPv4.rawAddress,
      ),
    )
    ..send([8], group, socket.port);
  await socket.firstWhere((event) => event == RawSocketEvent.read);
  assert('${socket.receive()!.data}' == '[8]');
  socket
    ..leaveMulticast(group, loopback)
    ..close();
}

/// An option of the system is read as it was written.
Future<void> options() async {
  final tcp = RawSocketOption.levelTcp;
  const noDelay = 1;
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final socket = await Socket.connect(server.address, server.port);
  for (final on in [true, false]) {
    socket.setRawOption(RawSocketOption.fromBool(tcp, noDelay, on));
    final option = RawSocketOption(tcp, noDelay, Uint8List(4));
    assert(socket.getRawOption(option).any((byte) => byte != 0) == on);
  }
  socket.destroy();
  final remote = Future.sync(() => socket.remoteAddress);
  assert(await remote.then((_) => false, onError: (_) => true));
  await server.close();
}

/// Descriptors go from one side to the other.
Future<void> handles() async {
  if (Platform.isWindows) return noMessages();
  final path = '${Directory.systemTemp.path}/h$pid';
  final host = InternetAddress(path, type: InternetAddressType.unix);
  final server = await RawServerSocket.bind(host, 0);
  final accepted = server.first;
  final client = await RawSocket.connect(host, 0);
  final other = await accepted;
  final file = File('$path.txt')..writeAsStringSync('contents');
  final opened = file.openSync();
  assert(
    client.sendMessage(
          [
            SocketControlMessage.fromHandles([ResourceHandle.fromFile(opened)]),
          ],
          [1, 2],
        ) ==
        2,
  );
  opened.closeSync();
  await other.firstWhere((event) => event == RawSocketEvent.read);
  final message = other.readMessage()!;
  assert('${message.data}' == '[1, 2]');
  final handle = message.controlMessages.single.extractHandles().single;
  final received = handle.toFile();
  assert(utf8.decode(received.readSync(20)) == 'contents');
  assert(await fails<StateError>(handle.toFile));
  received.closeSync();
  await otherHandles(client, other);
  await client.close();
  await other.close();
  file.deleteSync();
  File(path).deleteSync();
}

/// Each kind of descriptor that [client] sends works for who gets it.
Future<void> otherHandles(RawSocket client, RawSocket other) async {
  final host = InternetAddress.loopbackIPv4;
  final toRead = Pipe.createSync(), toWrite = Pipe.createSync();
  final server = await ServerSocket.bind(host, 0), first = server.first;
  final socket = await Socket.connect(host, server.port), peer = await first;
  final rawServer = await RawServerSocket.bind(host, 0);
  final rawFirst = rawServer.first;
  final raw = await RawSocket.connect(host, rawServer.port);
  final rawPeer = await rawFirst;
  final datagrams = await RawDatagramSocket.bind(host, 0);
  final receiver = await RawDatagramSocket.bind(host, 0);
  client.sendMessage(
    [
      SocketControlMessage.fromHandles([
        ResourceHandle.fromReadPipe(toRead.read),
        ResourceHandle.fromWritePipe(toWrite.write),
        ResourceHandle.fromSocket(socket),
        ResourceHandle.fromRawSocket(raw),
        ResourceHandle.fromRawDatagramSocket(datagrams),
        ResourceHandle.fromStdin(stdin),
        ResourceHandle.fromStdout(stdout),
      ]),
    ],
    [1],
  );
  SocketMessage? message;
  while ((message ??= other.readMessage()) == null) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  final [read, write, stream, rawStream, sender, input, output] = [
    for (final part in message!.controlMessages) ...part.extractHandles(),
  ];
  toRead.write.add([1, 2]);
  await toRead.write.close();
  assert('${await read.toReadPipe().single}' == '[1, 2]');
  final writer = write.toWritePipe()..add([3]);
  await writer.close();
  assert('${await toWrite.read.first}' == '[3]');
  final received = stream.toSocket()..add([4]);
  await received.flush();
  assert('${await peer.first}' == '[4]');
  final receivedRaw = rawStream.toRawSocket();
  assert(receivedRaw.write([5, 6]) == 2);
  await rawPeer.firstWhere((event) => event == RawSocketEvent.read);
  assert('${rawPeer.read()}' == '[5, 6]');
  final receivedSender = sender.toRawDatagramSocket()
    ..send([7], host, receiver.port);
  await receiver.firstWhere((event) => event == RawSocketEvent.read);
  assert('${receiver.receive()!.data}' == '[7]');
  input.toFile().closeSync();
  output.toFile()
    ..writeStringSync('to the standard output\n')
    ..closeSync();
  for (final end in [
    ...[socket.destroy, peer.destroy, received.destroy],
    ...[raw.close, rawPeer.close, receivedRaw.close],
    ...[datagrams.close, receiver.close, receivedSender.close],
    ...[server.close, rawServer.close],
  ]) {
    end();
  }
}

Future<void> noMessages() async {
  final server = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final client = await RawSocket.connect(server.address, server.port);
  assert(await fails<UnsupportedError>(() => client.sendMessage([], [1])));
  assert(await fails<UnsupportedError>(client.readMessage));
  await client.close();
  await server.close();
}

/// The operations of a synchronous socket wait, so the other side is another
/// program.
Future<void> waiting() async {
  if (!File('/usr/bin/nc').existsSync()) return;
  final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = free.port;
  await free.close();
  final other = await Process.start('nc', ['-l', '127.0.0.1', '$port']);
  RawSynchronousSocket? socket;
  while (socket == null) {
    try {
      socket = RawSynchronousSocket.connectSync('127.0.0.1', port);
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
  other.stdin.write('question');
  await other.stdin.flush();
  final buffer = Uint8List(20);
  assert(socket.readIntoSync(buffer, 2) == 8 && buffer[2] == 0x71);
  socket
    ..writeFromSync(utf8.encode('xanswer'), 1)
    ..shutdown(SocketDirection.send);
  assert(await utf8.decodeStream(other.stdout) == 'answer');
  other.kill();
  await other.exitCode;
  assert(socket.readSync(5) == null);
  socket.closeSync();
}
