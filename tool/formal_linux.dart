part of 'formal.dart';

Future<void> _checkLinuxStack(String lean, String bin) async {
  final (:body, :data) = linuxMainStackQuery();
  final file = File('$lean/.lake/LinuxStack.lean');
  final out = <String>['import dartc.runtime.linux_stack', 'open linuxStack'];
  _verifyStackCalls(body, out);
  const top = 1 << 45, frame = top - 8192, soft = 8 << 20;
  const start = top - (128 << 10);
  if (String.fromCharCodes(data.values.single) != '/proc/self/maps\x00') {
    throw StateError('Unexpected process map path');
  }
  var checks = 0;
  void run({
    String fault = 'ok',
    int size = soft,
    int lo = start,
    int hi = top,
    int page = 4096,
    int fd = 17,
  }) {
    _checkStackRun(
      body,
      data.keys.single,
      out,
      fault,
      size,
      lo,
      hi,
      page,
      fd,
      checks == 0,
    );
    checks++;
  }

  run(fd: 0);
  run(page: 65536, size: soft + 65535);
  run(size: top - start);
  run(size: top - start - 1);
  run(size: -1);
  run(lo: frame + 1);
  run(lo: frame - soft, hi: frame);
  for (final fault in ['limit', 'openFile', 'query']) {
    run(fault: fault);
  }
  for (final fault in ['attributes', 'stack']) {
    run(fault: fault, size: -1);
  }
  _rewrote(checks, 'linuxMainStackQuery');
  file.writeAsStringSync('${out.join('\n')}\n');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln('Lean accepts $checks Linux initial stack traces.');
}

void _verifyStackCalls(LirFunction body, List<String> out) {
  verifyLir(body, {
    for (final entry in const {
      'getrlimit': 2,
      'open': 2,
      'ioctl': 3,
      'close': 1,
      'pthread_self': 0,
      'pthread_getattr_np': 2,
      'pthread_attr_getstack': 3,
      'pthread_attr_destroy': 1,
      'abort': 0,
    }.entries)
      (library: 'libc', name: entry.key): entry.value,
  });
  // Observe the final calls, including the vector count before each E8.
  String symbol(Declaration d) => d.name;
  const state = {heapState: 128};
  final arm = FunctionEmitter(body, 'entry', symbol, isolated: state).emit()!;
  final x64 = compileFunction(body, 'entry', symbol, isolated: state);
  for (final name in ['open', 'ioctl']) {
    int site(Fragment code) => code.relocations
        .singleWhere((r) => r.kind.isCall && r.symbol == name)
        .offset;
    final branch = ByteData.sublistView(arm.code).getUint32(site(arm), .little);
    if (branch >>> 26 != 0x25) throw StateError('Expected BL $name');
    final end = site(x64);
    final call = x64.code.sublist(end - 6, end);
    out.add('example : count $call 0 = true := by decide +kernel');
    out.add(
      'example : count ${[...call]..[1] = 1} 0 = false := by decide +kernel',
    );
  }
}

void _checkStackRun(
  LirFunction body,
  String path,
  List<String> out,
  String fault,
  int size,
  int lo,
  int hi,
  int page,
  int fd,
  bool corrupt,
) {
  const top = 1 << 45, frame = top - 8192;
  const attr = top - (4 << 20);
  final m = _HeapTrace(1, true);
  m._sp = frame + 104;
  m.code[body.declaration] = body;
  m.constants = {path: 1024};
  for (var i = 0; i < 104; i += 8) {
    m.store(frame + i, 91);
  }
  final calls = <String>[], query = <int>[];
  // C int results may have arbitrary high halves. File descriptor zero
  // is a success, including when the command inherited no stdin.
  int result(bool fail) => fail ? 0xffffffff : 5 << 32;
  m.system = (name, args) {
    calls.add('("$name", $args)');
    switch (name) {
      case 'getrlimit':
        m.store(args[1], size);
        return result(fault == 'limit');
      case 'open':
        return fault == 'openFile' ? 0xffffffff : (5 << 32) | fd;
      case 'ioctl':
        for (final i in [0, 8, 16, 80, 88, 96]) {
          query.add(m.load(args[2] + i));
        }
        if (fault == 'query') return result(true);
        m.store(args[2] + 24, lo);
        m.store(args[2] + 32, hi);
        m.store(args[2] + 48, page);
        return result(false);
      case 'pthread_self':
        return 23;
      case 'pthread_getattr_np':
        return result(fault == 'attributes');
      case 'pthread_attr_getstack':
        m.store(args[1], attr);
        m.store(args[2], top - attr);
        return result(fault == 'stack');
      case 'abort':
        throw _HeapTrace._abort;
      case 'close' || 'pthread_attr_destroy':
        return result(false);
      default:
        throw StateError('Unexpected call to $name');
    }
  };
  int? answer;
  try {
    answer = m.call(body.declaration, []);
  } on Declaration catch (id) {
    if (id != _HeapTrace._abort) rethrow;
  }
  final input =
      '⟨$frame, ${_nat64(size)}, $lo, $hi, $page, $fd, $attr, .$fault⟩';
  final actual = answer == null ? 'none' : '(some $answer)';
  final check = 'accepts $input';
  out.add('example : $check $calls $query $actual = true := by decide +kernel');
  if (corrupt) _stackFaults(out, check, calls, query, actual, answer!);
}

void _stackFaults(
  List<String> out,
  String check,
  List<String> calls,
  List<int> query,
  String actual,
  int answer,
) {
  out.add(
    'example : $check $calls $query (some ${answer - 1}) = false := by decide +kernel',
  );
  out.add(
    'example : $check $calls ${[...query]..[2] += 1} $actual = false := by decide +kernel',
  );
  out.add(
    'example : $check ${calls.where((s) => !s.startsWith('("close"')).toList()} $query $actual = false := by decide +kernel',
  );
}
