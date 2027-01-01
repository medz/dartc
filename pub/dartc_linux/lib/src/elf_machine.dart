part of '../dartc_linux.dart';

/// The loader and dynamic relocations for each Linux ABI.
extension on ElfMachine {
  String get interpreter => this == .arm64
      ? '/lib/ld-linux-aarch64.so.1'
      : '/lib64/ld-linux-x86-64.so.2';
  int get slotRelocation => this == .arm64 ? 1025 : 6;
  int get copyRelocation => this == .arm64 ? 1024 : 5;
  int get baseRelocation => this == .arm64 ? 1027 : 8;
  int get indirectRelocation => this == .arm64 ? 1032 : 37;
  int get resolverBytes => this == .arm64 ? 48 : 53;
  int get resolverReach => this == .arm64 ? 1 << 32 : 1 << 31;
  Uint8List resolveBases(int at, int table) => this == .arm64
      ? _ElfBaseFixups.arm64(at, table)
      : _ElfBaseFixups.x64(at, table);

  int get stubBytes => this == .arm64 ? arm64StubBytes : x64StubBytes;
  Uint8List stubs(List<String> names, int address, int slots) => this == .arm64
      ? arm64Stubs(names, address, slots)
      : x64Stubs(names.length, address, slots);
}
