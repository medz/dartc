/// Counts the instructions that a program executes, with DynamoRIO.
///
/// The container of CI and of most developers has no hardware counters, and
/// callgrind takes some fifty times as long as the program. DynamoRIO takes
/// three to five, and tells the count of each block of code, so that the gate
/// can hold functions apart.
library;

import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_digest/dartc_digest.dart';

const _version = '11.3.0';
const _archive =
    'https://github.com/DynamoRIO/dynamorio/releases/download/'
    'release_$_version-1/DynamoRIO-Linux-$_version.tar.gz';
const _sha256 =
    'ae02049df5c4daeb82d4087aaa0d38bf58cdd26b38fb6042dccf27cbc32ceed9';

/// The client of DynamoRIO, which has to be native code. Each block of the
/// program adds one to its own cell when it runs, without touching the flags.
/// At the end it writes `<offset in the program> <instructions>` for each.
const _client = r'''
#include <stdint.h>
#include "dr_api.h"

typedef struct { uint64_t offset, size, runs; } block_t;
#define CHUNK 4096
static block_t *chunks[4096];
static unsigned used;
static void *lock;
static app_pc start, end;
static char path[4096];

static block_t *add(app_pc pc, unsigned size) {
    dr_mutex_lock(lock);
    if (used % CHUNK == 0)
        chunks[used / CHUNK] = dr_global_alloc(CHUNK * sizeof(block_t));
    block_t *b = &chunks[used / CHUNK][used % CHUNK];
    used++;
    dr_mutex_unlock(lock);
    b->offset = (uint64_t)(pc - start);
    b->size = size;
    b->runs = 0;
    return b;
}

static dr_emit_flags_t block(void *dc, void *tag, instrlist_t *bb,
                             bool for_trace, bool translating) {
    // The clock of the kernel, which runs in the process too, reads the time
    // again when that has just changed.
    app_pc pc = dr_fragment_app_pc(tag);
    if (pc < start || pc >= end)
        return DR_EMIT_DEFAULT;
    unsigned size = 0;
    for (instr_t *i = instrlist_first_app(bb); i; i = instr_get_next_app(i))
        size++;
    if (size == 0)
        return DR_EMIT_STORE_TRANSLATIONS;
    block_t *b = add(pc, size);
    instr_t *at = instrlist_first(bb);
    opnd_t xax = opnd_create_reg(DR_REG_XAX);
    opnd_t xcx = opnd_create_reg(DR_REG_XCX);
    opnd_t cell = OPND_CREATE_MEM64(DR_REG_XAX, 0);
    dr_save_reg(dc, bb, at, DR_REG_XAX, SPILL_SLOT_1);
    dr_save_reg(dc, bb, at, DR_REG_XCX, SPILL_SLOT_2);
    instrlist_meta_preinsert(bb, at, INSTR_CREATE_mov_imm(dc, xax,
        OPND_CREATE_INTPTR(&b->runs)));
    instrlist_meta_preinsert(bb, at, INSTR_CREATE_mov_ld(dc, xcx, cell));
    instrlist_meta_preinsert(bb, at, INSTR_CREATE_lea(dc, xcx,
        OPND_CREATE_MEM_lea(DR_REG_XCX, DR_REG_NULL, 0, 1)));
    instrlist_meta_preinsert(bb, at, INSTR_CREATE_mov_st(dc, cell, xcx));
    dr_restore_reg(dc, bb, at, DR_REG_XCX, SPILL_SLOT_2);
    dr_restore_reg(dc, bb, at, DR_REG_XAX, SPILL_SLOT_1);
    return DR_EMIT_STORE_TRANSLATIONS;
}

static void finish(void) {
    file_t f = dr_open_file(path, DR_FILE_WRITE_OVERWRITE);
    for (unsigned i = 0; i < used; i++) {
        block_t *b = &chunks[i / CHUNK][i % CHUNK];
        if (b->runs != 0)
            dr_fprintf(f, "%llu %llu\n", (unsigned long long)b->offset,
                       (unsigned long long)(b->runs * b->size));
    }
    dr_close_file(f);
}

DR_EXPORT void dr_client_main(client_id_t id, int argc, const char *argv[]) {
    DR_ASSERT(argc == 2);
    dr_snprintf(path, sizeof(path), "%s", argv[1]);
    module_data_t *program = dr_get_main_module();
    start = program->start;
    end = program->end;
    dr_free_module_data(program);
    lock = dr_mutex_create();
    dr_register_bb_event(block);
    dr_register_exit_event(finish);
}
''';

/// A ready DynamoRIO and its client.
final class Counter._(final String _run, final String _library) {
  static final _processors = permittedProcessors();
  static var _counts = 0;

  /// Uses the DynamoRIO of `DYNAMORIO_HOME`, or fetches it into [cache], and
  /// builds the client there with gcc.
  static Future<Counter> prepare(Directory cache) async {
    if (Abi.current() != Abi.linuxX64) {
      throw UnsupportedError('Instructions are counted on Linux x64 only.');
    }
    var home = Platform.environment['DYNAMORIO_HOME'];
    if (home == null) {
      home = '${cache.absolute.path}/dynamorio-$_version';
      if (!File('$home/bin64/drrun').existsSync()) await _fetch(home);
    }
    final source = '${cache.absolute.path}/count.c';
    final library = '${cache.absolute.path}/libcount.so';
    cache.createSync(recursive: true);
    final written = File(source);
    if (!written.existsSync() ||
        written.readAsStringSync() != _client ||
        !File(library).existsSync()) {
      written.writeAsStringSync(_client);
      await _do('gcc', [
        '-shared',
        '-fPIC',
        '-O2',
        '-DLINUX',
        '-DX86_64',
        '-I$home/include',
        '-o',
        library,
        source,
        '$home/lib64/release/libdynamorio.so',
      ]);
    }
    return Counter._('$home/bin64/drrun', library);
  }

  /// The instructions that [command] executes on one processor, in an environment of only
  /// [environment], by the offset in the program of each block. The counts go
  /// through the file [output].
  Future<List<(int, int)>> count(
    List<String> command,
    String output, {
    Map<String, String> environment = const {},
  }) async {
    final report = File(output);
    if (report.existsSync()) report.deleteSync();
    await _do('taskset', [
      // Threads would wait for each other, for longer the busier the host is.
      '-c',
      '${_processors[_counts++ % _processors.length]}',
      _run,
      // Blocks as they are in the program: traces only slow a short run, and
      // a jump that is followed would not be counted.
      '-disable_traces',
      '-max_elide_jmp',
      '0',
      '-max_elide_call',
      '0',
      '-c',
      _library,
      report.absolute.path,
      '--',
      ...command,
    ], environment: environment);
    return [
      for (final line in report.readAsLinesSync())
        if (line.split(' ') case [final offset, final count])
          (int.parse(offset), int.parse(count)),
    ];
  }
}

/// The processors that this process may use.
List<int> permittedProcessors() {
  final list = File('/proc/self/status')
      .readAsLinesSync()
      .firstWhere((line) => line.startsWith('Cpus_allowed_list:'))
      .split(':')
      .last;
  return [
    for (final range in list.trim().split(','))
      if (range.split('-').map(int.parse).toList() case final ends)
        for (var i = ends.first; i <= ends.last; i++) i,
  ];
}

Future<void> _fetch(String home) async {
  final file = File('$home.tar.gz');
  file.parent.createSync(recursive: true);
  await _do('curl', ['-fsSL', '-o', file.path, _archive]);
  if (hexOf(sha256(file.readAsBytesSync())) != _sha256) {
    throw StateError('${file.path} is not the archive of DynamoRIO $_version.');
  }
  Directory(home).createSync(recursive: true);
  await _do('tar', [
    'xzf',
    file.path,
    '-C',
    home,
    '--strip-components=1',
    '--wildcards',
    // Of its gigabyte, what a run and a build of the client need.
    '--exclude=*.debug',
    '*/bin64/drrun',
    '*/lib64/release/*',
    '*/include/*',
  ]);
  file.deleteSync();
}

Future<void> _do(
  String program,
  List<String> arguments, {
  Map<String, String>? environment,
}) async {
  final result = await Process.run(
    program,
    arguments,
    environment: environment,
    includeParentEnvironment: environment == null,
  );
  if (result.exitCode != 0) {
    throw StateError(
      'Failed with ${result.exitCode}: $program ${arguments.join(' ')}\n'
      '${result.stdout}${result.stderr}',
    );
  }
}
