@Native<Int64 Function(Int64, Int64, Int64)>(symbol: 'readlink')
external int _readProgramLink(int path, int buffer, int size);

final _programLink = Uint8List.fromList('/proc/self/exe\x00'.codeUnits);

int _readProgramPath(Uint8List bytes) => _readProgramLink(
  dataAddress(_programLink),
  dataAddress(bytes),
  bytes.length,
);
