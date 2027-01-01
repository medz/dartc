part of '../dartc_linux.dart';

/// The version that a program means by each function of which glibc has several.
/// A loader gives one that names none the oldest. Those that came after the
/// oldest glibc on which programs run are left out, as they only differ in how
/// they report errors.
/// https://sourceware.org/git/?p=glibc.git;a=tree;f=sysdeps/unix/sysv/linux/x86_64/64;hb=glibc-2.39
final _glibcVersions = _versionsOf(const {
  '2.22': 'fmemopen',
  '2.23': 'lgamma lgammaf lgammal',
  '2.24': 'quick_exit',
  '2.27': 'exp2f expf glob glob64 log2f logf powf',
  '2.29': 'exp exp2 log log2 pow',
  '2.31':
      'totalorder totalorderf totalorderf128 totalorderf32 totalorderf32x '
      'totalorderf64 totalorderf64x totalorderl totalordermag '
      'totalordermagf totalordermagf128 totalordermagf32 '
      'totalordermagf32x totalordermagf64 totalordermagf64x totalordermagl',
  '2.32': 'exp10f pthread_attr_setaffinity_np pthread_getaffinity_np',
  '2.34':
      'lio_listio lio_listio64 pthread_attr_getaffinity_np pthread_kill '
      'pthread_setaffinity_np timer_create timer_delete timer_getoverrun '
      'timer_gettime timer_settime',
});

/// Those from before 2.17, with which glibc began for ARM64.
final _x64Versions = _versionsOf(const {
  '2.3': 'realpath',
  '2.3.2':
      'pthread_cond_broadcast pthread_cond_destroy pthread_cond_init '
      'pthread_cond_signal pthread_cond_timedwait pthread_cond_wait',
  '2.3.3': 'nftw nftw64',
  '2.3.4': 'regexec sched_getaffinity sched_setaffinity',
  '2.14': 'memcpy',
  '2.15': 'posix_spawn posix_spawnp',
});

Map<String, String> _versionsOf(Map<String, String> names) => {
  for (final MapEntry(key: version, value: names) in names.entries)
    for (final name in names.split(' ')) name: 'GLIBC_$version',
};

/// The bytes of each variable of glibc for which code can be built to have it
/// in the program. Names of one variable are on one line.
const _glibcVariables = {
  'stdin': 8,
  'stdout': 8,
  'stderr': 8,
  'environ __environ _environ': 8,
  'optarg': 8,
  'optind': 4,
  'opterr': 4,
  'optopt': 4,
  'timezone __timezone': 8,
  'daylight __daylight': 4,
  'tzname __tzname': 16,
  'in6addr_any': 16,
  'in6addr_loopback': 16,
  'program_invocation_name __progname_full': 8,
  'program_invocation_short_name __progname': 8,
  'signgam __signgam': 4,
};

/// The sizes of the variables of the C library by their names.
final linuxVariables = {
  for (final MapEntry(key: names, value: size) in _glibcVariables.entries)
    for (final name in names.split(' ')) name: size,
};

/// All names of the variable [name].
List<String> _namesOfVariable(String name) => _glibcVariables.keys
    .map((names) => names.split(' '))
    .firstWhere((names) => names.contains(name));

/// Which version of each of the [_imported] functions code of C means. What the
/// program itself looks up has only one.
final class _Versions(
  final List<String> _imported,
  final String Function(String) _provider,
  final ElfNames _names, {
  required final ElfMachine machine,
  required final int symbols,
}) {
  /// By library, the number of each version.
  late final _libraries = () {
    final result = <String, Map<String, int>>{};
    var next = 2;
    for (final symbol in _imported) {
      final version = _versionOf(symbol);
      if (version == null) continue;
      final versions = result[_provider(importedName(symbol))] ??= {};
      versions[version] ??= next++;
    }
    return result;
  }();

  String? _versionOf(String symbol) {
    final name = importedName(symbol);
    if (name == symbol) return null;
    return _glibcVersions[name] ??
        (machine == .x64 ? _x64Versions[name] : null);
  }

  bool get isNotEmpty => _libraries.isNotEmpty;
  int get libraryCount => _libraries.length;

  void nameAll() {
    for (final MapEntry(:key, :value) in _libraries.entries) {
      _names[key];
      for (final version in value.keys) {
        _names[version];
      }
    }
  }

  /// A number for each symbol, where one is any version.
  late final Uint8List ofSymbols = () {
    final out = ByteWriter(.little)..u16(0);
    for (var i = 0; i < symbols; i++) {
      final symbol = i < _imported.length ? _imported[i] : '';
      final version = _versionOf(symbol);
      out.u16(
        version == null
            ? 1
            : _libraries[_provider(importedName(symbol))]![version]!,
      );
    }
    return out.finish();
  }();

  late final Uint8List needed = () {
    const headBytes = 16, versionBytes = 16;
    final out = ByteWriter(.little);
    var left = _libraries.length;
    _libraries.forEach((library, versions) {
      final bytes = headBytes + versions.length * versionBytes;
      out
        ..u16(1)
        ..u16(versions.length)
        ..u32(_names[library])
        ..u32(headBytes)
        ..u32(--left == 0 ? 0 : bytes);
      var rest = versions.length;
      versions.forEach((version, number) {
        out
          ..u32(elfHash(version))
          ..u16(0)
          ..u16(number)
          ..u32(_names[version])
          ..u32(--rest == 0 ? 0 : versionBytes);
      });
    });
    return out.finish();
  }();
}
