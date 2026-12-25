part of 'system.dart';

/// The processes that this isolate started and did not wait for yet. The number
/// of one stays its own as long as a handle for it is open.
final _children = <int, int>{};

/// The text in UTF-16 with a zero at the end.
Bytes wideText(String text) {
  final wide = Bytes(2 * text.length + 2);
  for (var i = 0; i < text.length; i++) {
    wide.set16(2 * i, text.codeUnitAt(i));
  }
  return wide;
}

/// One text for all arguments, which the C runtime of the new process takes
/// apart. [Its rules](https://learn.microsoft.com/cpp/c-language/parsing-c-command-line-arguments)
/// give backslashes a meaning only before a quotation mark.
String _quotedArgument(String text) {
  if (text.isNotEmpty && !' \t\n\v"'.split('').any(text.contains)) return text;
  return '"${text.split('"').map(_beforeQuote).join(r'\"')}"';
}

/// [part] with the backslashes at its end twice, as a quotation mark follows.
String _beforeQuote(String part) {
  var start = part.length;
  while (start > 0 && part[start - 1] == r'\') {
    start--;
  }
  return '$part${part.substring(start)}';
}

/// A call of the shell. It takes the text between the outer quotation marks as
/// it is, where a caret takes the meaning of the next character.
String _shellCommand(String program, List<String> arguments) {
  final windows = environment['SYSTEMROOT'] ?? r'C:\Windows';
  final command = [program, ...arguments]
      .map(_quotedArgument)
      .join(' ')
      .split('')
      .map((unit) => '()%!^"<>&|'.contains(unit) ? '^$unit' : unit)
      .join();
  return '"$windows\\system32\\cmd.exe" /d /s /c "$command"';
}

/// Variables as the new process gets them, or none to give it those of this
/// one. Only the case tells some names apart, of which the last counts.
Bytes _variableBlock(Map<String, String> variables) {
  final entries = {
    for (final MapEntry(:key, :value) in variables.entries)
      key.toUpperCase(): '$key=$value\x00',
  };
  final names = entries.keys.toList()..sort();
  return wideText('${names.map((name) => entries[name]!).join()}\x00');
}

int _startWindowsProcess({
  required String program,
  required List<String> arguments,
  required Map<String, String> environment,
  required String? directory,
  required (int, int, int)? files,
  required bool isDetached,
  required bool runsInShell,
}) {
  final command = wideText(
    runsInShell
        ? _shellCommand(program, arguments)
        : [program, ...arguments].map(_quotedArgument).join(' '),
  );
  final variables = _variableBlock(environment);
  final place = directory == null ? Bytes(0) : wideText(directory);
  final (input, output, error) = files ?? (0, 1, 2);
  final handles = [
    for (final file in [input, output, error]) _duplicate(_handleOf(file)),
  ];
  // The place stays where it is, since the list keeps its address.
  final memory = mapMemory(_startBytes);
  _fillStart(memory, handles);
  const isWide = 0x400;
  const hasList = 0x80000;
  const withoutConsole = 8;
  final made = Bytes(24);
  final result = _called(
    _createProcess(
      0,
      addressOf(command),
      0,
      0,
      1,
      isWide | hasList | (isDetached ? withoutConsole : 0),
      addressOf(variables),
      directory == null ? 0 : addressOf(place),
      memory,
      addressOf(made),
    ),
  );
  _deleteList(memory + _startSize);
  unmapMemory(memory, _startBytes);
  handles.where((handle) => handle != 0).forEach(_closeHandle);
  if (result < 0) return result;
  _closeHandle(made.getInt64(8));
  final process = made.getUint32(16);
  _children[process] = _own(made.getInt64(0));
  return process;
}

/// A handle for the same as [handle] that new processes can inherit, or zero if
/// there is nothing.
int _duplicate(int handle, {bool inherits = true}) {
  const own = -1;
  const sameAccess = 2;
  final made = Bytes(8);
  _duplicateHandle(
    own,
    handle,
    own,
    addressOf(made),
    0,
    inherits ? 1 : 0,
    sameAccess,
  );
  return made.getInt64(0);
}

const _startBytes = 4096;

/// The size of a `STARTUPINFOEXW`.
const _startSize = 112;

/// Writes a `STARTUPINFOEXW` to [memory] with [handles] as the standard files,
/// which are all that the new process inherits.
void _fillStart(int memory, List<int> handles) {
  const usesHandles = 0x100;
  const handleList = 0x20002;
  const list = _startSize;
  const inherited = _startBytes - 32;
  store32(memory, _startSize);
  store32(memory + 60, usesHandles);
  for (final (i, handle) in handles.indexed) {
    store64(memory + 80 + 8 * i, handle);
  }
  store64(memory + 104, memory + list);
  final given = handles.where((handle) => handle != 0).toList();
  for (final (i, handle) in given.indexed) {
    store64(memory + inherited + 8 * i, handle);
  }
  final size = Bytes(8)..set64(0, inherited - list);
  _makeList(memory + list, 1, 0, addressOf(size));
  if (given.isEmpty) return;
  _updateList(
    memory + list,
    0,
    handleList,
    memory + inherited,
    8 * given.length,
    0,
    0,
  );
}

int _waitForWindowsProcess(int process) {
  final handle = _children.remove(process)!;
  _waitForObject(handle, _forever);
  final status = Bytes(4);
  _exitCode(handle, addressOf(status));
  closeFile(handle);
  return status.getInt32(0);
}

int _openWindowsProcess(int process) =>
    _openRecord(_eventKind, _duplicate(_children[process]!, inherits: false));

/// Ends [process], which no signal can ask for that.
int _endWindowsProcess(int process) {
  const terminates = 1;
  final handle = _openProcess(terminates, 0, process);
  if (handle == 0) return -_failureCode();
  final result = _called(_terminateProcess(handle, 1));
  _closeHandle(handle);
  return result < 0 ? result : 0;
}
