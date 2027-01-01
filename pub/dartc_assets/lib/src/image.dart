import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Why programs for [target], such as `macos_arm64`, cannot load [bytes] as
/// a dynamic library called [name], or the install name or SONAME of one they can.
({String? problem, String? installName}) inspectLibrary(
  Uint8List bytes,
  String name,
  String target,
) {
  final data = ByteData.sublistView(bytes);
  final label = target.replaceAll('_', '-');
  final (wanted, found) = switch (target) {
    'macos_arm64' => ('a Mach-O arm64 dynamic library', _machO(data, _arm64)),
    'macos_x64' => ('a Mach-O x86-64 dynamic library', _machO(data, _x64)),
    'linux_arm64' => ('an ELF AArch64 shared library', _elf(data, _elfAarch64)),
    'linux_x64' => ('an ELF x86-64 shared library', _elf(data, _elfX64)),
    'windows_arm64' => ('an ARM64 DLL', _dll(data, _peArm64)),
    'windows_x64' => ('an x86-64 DLL', _dll(data, _peX64)),
    _ => throw ArgumentError.value(target, 'target'),
  };
  final problem = switch (found) {
    _Library() => null,
    _MissingSignature() =>
      '$name has no code signature; sign it, for example with codesign -s -.',
    _Other(:final what) => '$name is $what; $label needs $wanted.',
  };
  return (
    problem: problem,
    installName: found is _Library ? found.installName : null,
  );
}

/// Whether what [file] holds from [at] on is an object of C or a library of
/// objects, not a dynamic library.
bool isLinkable(RandomAccessFile file, [int at = 0]) {
  file.setPositionSync(at);
  final data = ByteData.sublistView(file.readSync(32));
  if (data.lengthInBytes < 32) return false;
  return switch (data.getUint32(0)) {
    0x213c6172 => data.getUint32(4) == 0x63683e0a, // !<arch> and a new line.
    0x7f454c46 => data.getUint16(16, .little) == 1,
    0xcffaedfe || 0xcefaedfe => data.getUint32(12, .little) == 1,
    _ when _isCoff(data) => true,
    // What it has for one processor tells what it has for the others.
    _universalMagic when at == 0 => isLinkable(file, data.getUint32(16)),
    _ => false,
  };
}

/// Whether [data] starts an object of Windows, which has no magic number.
bool _isCoff(ByteData data) {
  final machine = data.getUint16(0, .little);
  final sections = data.getUint16(2, .little);
  if (machine == 0 && sections == 0xffff) return true;
  final options = data.getUint16(16, .little);
  return (machine == _peX64 || machine == _peArm64) && options == 0;
}

sealed class const _Header();

final class _Library(final String? installName) extends _Header;

final class const _Other(final String what) extends _Header;

final class _MissingSignature() extends _Header;

const _peX64 = 0x8664, _peArm64 = 0xaa64;

/// What is wrong with the DLL for [machine] in [data]. Windows tells libraries
/// apart by their paths, so names inside of them do not matter.
_Header _dll(ByteData data, int machine) {
  const isLibrary = 0x2000;
  final header = data.lengthInBytes < 64 ? -1 : data.getUint32(60, .little);
  if (header < 0 ||
      data.getUint16(0) != 0x4d5a ||
      header + 24 > data.lengthInBytes ||
      data.getUint32(header) != 0x50450000) {
    return _Other('not a PE file');
  }
  final found = data.getUint16(header + 4, .little);
  if (found != machine) {
    return _Other('PE for machine 0x${found.toRadixString(16)}');
  }
  return data.getUint16(header + 22, .little) & isLibrary == 0
      ? _Other('a PE program')
      : _Library(null);
}

const _elfX64 = 62, _elfAarch64 = 183;

/// What is wrong with the ELF shared library in [data] for [machine].
_Header _elf(ByteData data, int machine) {
  if (data.lengthInBytes < 64 || data.getUint32(0) != 0x7f454c46) {
    return _Other('not an ELF file');
  }
  if (data.getUint8(4) != 2 || data.getUint8(5) != 1) {
    return _Other('not a 64-bit little-endian ELF file');
  }
  final type = data.getUint16(16, .little);
  final found = data.getUint16(18, .little);
  final architecture = switch (found) {
    _elfX64 => 'x86-64',
    _elfAarch64 => 'AArch64',
    _ => 'machine $found',
  };
  if (found != machine) return _Other('ELF $architecture');
  if (type != 3) return _Other('an ELF $architecture file of type $type');
  // EI_OSABI can be generic (System V) or name the GNU extensions on Linux.
  final osAbi = data.getUint8(7);
  if (osAbi != 0 && osAbi != 3) {
    return _Other('ELF $architecture for OS ABI $osAbi');
  }
  return _elfName(data);
}

/// What the loader maps at [address], from [file] on.
final class _Segment(final int address, final int size, final int file);

/// The DT_SONAME of a shared library, found as the loader does.
_Header _elfName(ByteData data) {
  int word(int at) => data.getUint64(at, .little);
  bool holds(int at, int size) =>
      at >= 0 && size >= 0 && at <= data.lengthInBytes - size;
  const malformed = _Other('a malformed ELF shared library');
  final table = word(32), count = data.getUint16(56, .little);
  if (!holds(table, 56 * count)) return malformed;
  final loads = <_Segment>[];
  var dynamic = (0, 0);
  for (var at = table; at < table + 56 * count; at += 56) {
    final (file, address, size) = (word(at + 8), word(at + 16), word(at + 32));
    if (!holds(file, size)) return malformed;
    switch (data.getUint32(at, .little)) {
      case 1: // PT_LOAD
        loads.add(_Segment(address, size, file));
      case 2: // PT_DYNAMIC
        dynamic = (file, size);
    }
  }
  int? name, strings;
  for (var at = dynamic.$1; at + 16 <= dynamic.$1 + dynamic.$2; at += 16) {
    final tag = word(at);
    if (tag == 0) break;
    if (tag == 14) name = word(at + 8);
    if (tag == 5) strings = word(at + 8);
  }
  if (name == null) return _Library(null);
  for (final _Segment(:address, :size, :file) in loads) {
    final offset = (strings ?? -1) - address + name;
    if (offset < 0 || offset >= size) continue;
    final tail = Uint8List.sublistView(data, file + offset, file + size);
    final end = tail.indexOf(0);
    if (end < 0) break;
    return _Library(
      utf8.decode(Uint8List.sublistView(tail, 0, end), allowMalformed: true),
    );
  }
  return malformed;
}

const _machOMagic = 0xfeedfacf, _universalMagic = 0xcafebabe;
const _arm64 = 0x0100000c, _x64 = 0x01000007;
const _cpus = {_arm64: 'arm64', _x64: 'x86-64'};
const _dylib = 6, _codeSignature = 0x1d;
const _buildVersion = 0x32, _macos = 1, _idDylib = 0xd;

/// What is wrong with the Mach-O dynamic library for [cpu] in [data], which
/// may be universal.
_Header _machO(ByteData data, int cpu) {
  if (data.lengthInBytes >= 8 && data.getUint32(0) == _universalMagic) {
    final count = data.getUint32(4);
    for (var i = 0; i < count; i++) {
      final at = 8 + 20 * i;
      if (at + 20 > data.lengthInBytes) break;
      if (data.getUint32(at) != cpu) continue;
      final offset = data.getUint32(at + 8), size = data.getUint32(at + 12);
      if (offset + size > data.lengthInBytes) break;
      return _thinMachO(ByteData.sublistView(data, offset, offset + size), cpu);
    }
    return _Other('a universal file without ${_cpus[cpu]}');
  }
  return _thinMachO(data, cpu);
}

_Header _thinMachO(ByteData data, int wanted) {
  if (data.lengthInBytes < 32 || data.getUint32(0, .little) != _machOMagic) {
    return _Other('not a 64-bit Mach-O file');
  }
  final cpu = data.getUint32(4, .little);
  final name = _cpus[cpu] ?? 'of CPU type $cpu';
  if (cpu != wanted) return _Other('Mach-O $name');
  final type = data.getUint32(12, .little);
  if (type != _dylib) return _Other('a Mach-O $name file of type $type');
  final count = data.getUint32(16, .little);
  final end = 32 + data.getUint32(20, .little);
  if (end > data.lengthInBytes) return _Other('a truncated Mach-O file');
  var signed = false;
  String? installName;
  int? platform;
  var at = 32;
  for (var i = 0; i < count; i++) {
    if (at + 8 > end) return _Other('a truncated Mach-O load command');
    final command = data.getUint32(at, .little);
    final size = data.getUint32(at + 4, .little);
    final minimum = switch (command) {
      _buildVersion || _idDylib => 24,
      _codeSignature => 16,
      _ => 8,
    };
    if (size < minimum || at + size > end) {
      return _Other('a malformed Mach-O load command');
    }
    if (command == _codeSignature) signed = true;
    if (command == _idDylib) {
      // mach-o/loader.h, dylib_command. The offset of the name counts from
      // the start of the command.
      final offset = data.getUint32(at + 8, .little);
      final length = offset < size
          ? Uint8List.sublistView(data, at + offset, at + size).indexOf(0)
          : -1;
      if (length < 0) return _Other('a malformed Mach-O install name');
      installName = utf8.decode(
        Uint8List.sublistView(data, at + offset, at + offset + length),
        allowMalformed: true,
      );
    }
    // An image can target more than one platform. A macOS declaration
    // suffices, regardless of its position relative to the signature.
    if (platform != _macos) {
      platform = switch (command) {
        _buildVersion => data.getUint32(at + 8, .little),
        // LC_VERSION_MIN_* precedes LC_BUILD_VERSION.
        0x24 => _macos,
        0x25 => 2, // iOS
        0x2f => 3, // tvOS
        0x30 => 4, // watchOS
        _ => platform,
      };
    }
    at += size;
  }
  if (platform != null && platform != _macos) {
    return _Other('Mach-O $name for platform $platform');
  }
  // The x64 system also runs code that nobody signed, as its linker leaves it.
  return signed || cpu == _x64 ? _Library(installName) : _MissingSignature();
}
