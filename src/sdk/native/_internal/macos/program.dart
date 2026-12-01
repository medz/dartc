@Native<Int32 Function(Int64, Int64)>(symbol: '_NSGetExecutablePath')
external int _programPath(int buffer, int size);

int _readProgramPath(Uint8List bytes) {
  final size = Uint32List.fromList([bytes.length]);
  return _programPath(dataAddress(bytes), dataAddress(size)) < 0
      ? -1
      : bytes.indexOf(0);
}
