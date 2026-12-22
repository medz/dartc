part of 'system.dart';

/// The numbers of system calls, which differ between processors.
abstract final class _Call() {
  static int get nanosleep => isArm64 ? 101 : 35;
}
