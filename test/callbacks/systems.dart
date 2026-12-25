import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

bool get _isElsewhere => Platform.isMacOS || Platform.isIOS;

/// Does what only programs for other systems hold any code for.
void main() {
  if (_isElsewhere) elsewhere('/usr/lib/libSystem.B.dylib');
  if (Platform.isWindows) elsewhere('kernel32.dll');
  print(Platform.isLinux);
}

Future<void> elsewhere(String library) async {
  final found = await Isolate.run(
    () => DynamicLibrary.open(library).handle.address,
  );
  print(found != 0);
}
