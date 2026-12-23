import 'dart:async';
import 'dart:io';

/// Each operation that a program can replace asks for the replacement.
Future<void> main() async {
  exitCode = 1;
  final asked = _Asked();
  await IOOverrides.runWithIOOverrides(() async {
    Directory('d');
    Directory.current = '/x';
    assert(Directory.current.path == 'c' && Directory.systemTemp.path == 't');
    Link('l');
    assert(await FileSystemEntity.identical('a', 'b'));
    assert(!FileSystemEntity.identicalSync('a', 'b'));
    assert(await FileSystemEntity.type('a') == FileSystemEntityType.pipe);
    assert(FileSystemEntity.typeSync('a', followLinks: false) == .link);
    assert(!FileSystemEntity.isWatchSupported);
    File('f').watch(events: FileSystemEvent.delete);
    await FileStat.stat('s');
    FileStat.statSync('s');
    Socket.connect('h', 1, timeout: Duration.zero).ignore();
    Socket.startConnect('h', 2).ignore();
    ServerSocket.bind('h', 3, backlog: 4, shared: true).ignore();
    assert(_throwsStateError(() => exit(5)));
  }, asked);
  assert(
    asked.all.join('; ') ==
        'directory d; change /x; link l; same a b; sameSync a b; '
            'type a true; typeSync a false; watch f 4 false; stat s; '
            'statSync s; connect h 1 0:00:00.000000; start h 2; '
            'bind h 3 4 false true; exit 5',
  );
  exitCode = 0;
}

bool _throwsStateError(void Function() body) {
  try {
    body();
  } on StateError {
    return true;
  }
  return false;
}

final class _Asked() extends IOOverrides {
  final all = <String>[];

  @override
  Directory createDirectory(String path) {
    all.add('directory $path');
    return super.createDirectory(path);
  }

  @override
  Directory getCurrentDirectory() => super.createDirectory('c');

  @override
  void setCurrentDirectory(String path) => all.add('change $path');

  @override
  Directory getSystemTempDirectory() => super.createDirectory('t');

  @override
  Link createLink(String path) {
    all.add('link $path');
    return super.createLink(path);
  }

  @override
  Future<bool> fseIdentical(String path1, String path2) async {
    all.add('same $path1 $path2');
    return true;
  }

  @override
  bool fseIdenticalSync(String path1, String path2) {
    all.add('sameSync $path1 $path2');
    return false;
  }

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) async {
    all.add('type $path $followLinks');
    return .pipe;
  }

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) {
    all.add('typeSync $path $followLinks');
    return .link;
  }

  @override
  Stream<FileSystemEvent> fsWatch(String path, int events, bool recursive) {
    all.add('watch $path $events $recursive');
    return const Stream.empty();
  }

  @override
  bool fsWatchIsSupported() => false;

  @override
  Future<FileStat> stat(String path) {
    all.add('stat $path');
    return super.stat(path);
  }

  @override
  FileStat statSync(String path) {
    all.add('statSync $path');
    return super.statSync(path);
  }

  @override
  Future<Socket> socketConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) async {
    all.add('connect $host $port $timeout');
    throw StateError('');
  }

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
  }) async {
    all.add('start $host $port');
    throw StateError('');
  }

  @override
  Future<ServerSocket> serverSocketBind(
    Object? address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async {
    all.add('bind $address $port $backlog $v6Only $shared');
    throw StateError('');
  }

  @override
  Never exit(int code) {
    all.add('exit $code');
    throw StateError('');
  }
}
