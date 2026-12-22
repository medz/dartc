part of 'system.dart';

/// The numbers of system calls, which differ between processors: those of
/// asm-generic/unistd.h on ARM64 and of syscall_64.tbl on x64.
abstract final class _Call() {
  static int get nanosleep => isArm64 ? 101 : 35;
  static int get getCurrentDirectory => isArm64 ? 17 : 79;
  static int get getRandom => isArm64 ? 278 : 318;
  static int get openAt => isArm64 ? 56 : 257;
  static int get close => isArm64 ? 57 : 3;
  static int get read => isArm64 ? 63 : 0;
}

/// The directory that relative paths start at, for the calls that take one.
const _linuxCurrentDirectory = -100;
