part of 'io.dart';

/// Replaces parts of this library, such as in tests. What a subclass does not
/// override is as without it.
abstract base class IOOverrides() {
  static final _key = Object();
  static IOOverrides? _global;

  static IOOverrides? get current =>
      Zone.current[_key] as IOOverrides? ?? _global;

  /// The overrides in zones that have none themselves.
  static set global(IOOverrides? overrides) => _global = overrides;

  /// Runs [body] in a zone with the functions given in place of ours.
  static R runZoned<R>(
    R Function() body, {
    Directory Function(String)? createDirectory,
    Directory Function()? getCurrentDirectory,
    void Function(String)? setCurrentDirectory,
    Directory Function()? getSystemTempDirectory,
    File Function(String)? createFile,
    Future<FileStat> Function(String)? stat,
    FileStat Function(String)? statSync,
    Future<bool> Function(String, String)? fseIdentical,
    bool Function(String, String)? fseIdenticalSync,
    Future<FileSystemEntityType> Function(String, bool)? fseGetType,
    FileSystemEntityType Function(String, bool)? fseGetTypeSync,
    Stream<FileSystemEvent> Function(String, int, bool)? fsWatch,
    bool Function()? fsWatchIsSupported,
    Link Function(String)? createLink,
    Future<Socket> Function(
      dynamic,
      int, {
      dynamic sourceAddress,
      int sourcePort,
      Duration? timeout,
    })?
    socketConnect,
    Future<ConnectionTask<Socket>> Function(
      dynamic,
      int, {
      dynamic sourceAddress,
      int sourcePort,
    })?
    socketStartConnect,
    Future<ServerSocket> Function(
      dynamic,
      int, {
      int backlog,
      bool v6Only,
      bool shared,
    })?
    serverSocketBind,
    Stdin Function()? stdin,
    Stdout Function()? stdout,
    Stdout Function()? stderr,
    Never Function(int)? exit,
  }) => runWithIOOverrides(
    body,
    _Overrides(
      current,
      createDirectory,
      getCurrentDirectory,
      setCurrentDirectory,
      getSystemTempDirectory,
      createFile,
      stat,
      statSync,
      fseIdentical,
      fseIdenticalSync,
      fseGetType,
      fseGetTypeSync,
      fsWatch,
      fsWatchIsSupported,
      createLink,
      socketConnect,
      socketStartConnect,
      serverSocketBind,
      stdin,
      stdout,
      stderr,
      exit,
    ),
  );

  /// Runs [body] in a zone with [overrides].
  static R runWithIOOverrides<R>(R Function() body, IOOverrides overrides) =>
      Zone.current.fork(zoneValues: {_key: overrides}).run(body);

  Directory createDirectory(String path) => _Directory(path, toCString(path));
  Directory getCurrentDirectory() => _Directory._current;
  void setCurrentDirectory(String path) => _Directory._current = path;
  Directory getSystemTempDirectory() => _Directory._temporary;
  File createFile(String path) => _File(path, toCString(path));
  Future<FileStat> stat(String path) => _later(() => FileStat._stat(path));
  FileStat statSync(String path) => FileStat._stat(path);
  Future<bool> fseIdentical(String path1, String path2) =>
      _later(() => FileSystemEntity._identical(path1, path2));
  bool fseIdenticalSync(String path1, String path2) =>
      FileSystemEntity._identical(path1, path2);
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      _later(() => FileSystemEntity._type(path, followLinks));
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      FileSystemEntity._type(path, followLinks);
  Stream<FileSystemEvent> fsWatch(String path, int events, bool recursive) =>
      _watch(path, events, recursive);
  bool fsWatchIsSupported() => true;
  Link createLink(String path) => _Link(path, toCString(path));

  Future<Socket> socketConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => Socket._connect(host, port, sourceAddress, sourcePort, timeout);

  Future<ConnectionTask<Socket>> socketStartConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) => Socket._startConnect(host, port, sourceAddress, sourcePort);

  Future<ServerSocket> serverSocketBind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) => ServerSocket._bind(address, port, backlog, v6Only, shared);

  Never exit(int code) => exitProgram(code);
  Stdin get stdin => _stdin;
  Stdout get stdout => _stdout;
  Stdout get stderr => _stderr;
}

/// The functions given to [IOOverrides.runZoned], and for the others those of
/// the zone around it.
final class _Overrides(
  final IOOverrides? _outer,
  final Directory Function(String)? _createDirectory,
  final Directory Function()? _getCurrentDirectory,
  final void Function(String)? _setCurrentDirectory,
  final Directory Function()? _getSystemTempDirectory,
  final File Function(String)? _createFile,
  final Future<FileStat> Function(String)? _stat,
  final FileStat Function(String)? _statSync,
  final Future<bool> Function(String, String)? _identical,
  final bool Function(String, String)? _identicalSync,
  final Future<FileSystemEntityType> Function(String, bool)? _type,
  final FileSystemEntityType Function(String, bool)? _typeSync,
  final Stream<FileSystemEvent> Function(String, int, bool)? _watch,
  final bool Function()? _watchIsSupported,
  final Link Function(String)? _createLink,
  final Future<Socket> Function(
    dynamic,
    int, {
    dynamic sourceAddress,
    int sourcePort,
    Duration? timeout,
  })?
  _socketConnect,
  final Future<ConnectionTask<Socket>> Function(
    dynamic,
    int, {
    dynamic sourceAddress,
    int sourcePort,
  })?
  _socketStartConnect,
  final Future<ServerSocket> Function(
    dynamic,
    int, {
    int backlog,
    bool v6Only,
    bool shared,
  })?
  _serverSocketBind,
  final Stdin Function()? _standardInput,
  final Stdout Function()? _standardOutput,
  final Stdout Function()? _standardError,
  final Never Function(int)? _leave,
) extends IOOverrides {
  @override
  Directory createDirectory(String path) =>
      (_createDirectory ?? _outer?.createDirectory ?? super.createDirectory)(
        path,
      );

  @override
  Directory getCurrentDirectory() =>
      (_getCurrentDirectory ??
      _outer?.getCurrentDirectory ??
      super.getCurrentDirectory)();

  @override
  void setCurrentDirectory(String path) =>
      (_setCurrentDirectory ??
      _outer?.setCurrentDirectory ??
      super.setCurrentDirectory)(path);

  @override
  Directory getSystemTempDirectory() =>
      (_getSystemTempDirectory ??
      _outer?.getSystemTempDirectory ??
      super.getSystemTempDirectory)();

  @override
  File createFile(String path) =>
      (_createFile ?? _outer?.createFile ?? super.createFile)(path);

  @override
  Future<FileStat> stat(String path) =>
      (_stat ?? _outer?.stat ?? super.stat)(path);

  @override
  FileStat statSync(String path) =>
      (_statSync ?? _outer?.statSync ?? super.statSync)(path);

  @override
  Future<bool> fseIdentical(String path1, String path2) =>
      (_identical ?? _outer?.fseIdentical ?? super.fseIdentical)(path1, path2);

  @override
  bool fseIdenticalSync(String path1, String path2) =>
      (_identicalSync ?? _outer?.fseIdenticalSync ?? super.fseIdenticalSync)(
        path1,
        path2,
      );

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      (_type ?? _outer?.fseGetType ?? super.fseGetType)(path, followLinks);

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      (_typeSync ?? _outer?.fseGetTypeSync ?? super.fseGetTypeSync)(
        path,
        followLinks,
      );

  @override
  Stream<FileSystemEvent> fsWatch(String path, int events, bool recursive) =>
      (_watch ?? _outer?.fsWatch ?? super.fsWatch)(path, events, recursive);

  @override
  bool fsWatchIsSupported() =>
      (_watchIsSupported ??
      _outer?.fsWatchIsSupported ??
      super.fsWatchIsSupported)();

  @override
  Link createLink(String path) =>
      (_createLink ?? _outer?.createLink ?? super.createLink)(path);

  @override
  Future<Socket> socketConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => (_socketConnect ?? _outer?.socketConnect ?? super.socketConnect)(
    host,
    port,
    sourceAddress: sourceAddress,
    sourcePort: sourcePort,
    timeout: timeout,
  );

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  }) =>
      (_socketStartConnect ??
      _outer?.socketStartConnect ??
      super.socketStartConnect)(
        host,
        port,
        sourceAddress: sourceAddress,
        sourcePort: sourcePort,
      );

  @override
  Future<ServerSocket> serverSocketBind(
    address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) =>
      (_serverSocketBind ?? _outer?.serverSocketBind ?? super.serverSocketBind)(
        address,
        port,
        backlog: backlog,
        v6Only: v6Only,
        shared: shared,
      );

  @override
  Never exit(int code) => (_leave ?? _outer?.exit ?? super.exit)(code);

  @override
  Stdin get stdin => _standardInput?.call() ?? _outer?.stdin ?? super.stdin;

  @override
  Stdout get stdout =>
      _standardOutput?.call() ?? _outer?.stdout ?? super.stdout;

  @override
  Stdout get stderr => _standardError?.call() ?? _outer?.stderr ?? super.stderr;
}
