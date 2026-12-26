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
  static int get processId => isArm64 ? 172 : 39;
  static int get exitAll => isArm64 ? 94 : 231;
  static int get kill => isArm64 ? 129 : 62;
  static int get setAction => isArm64 ? 134 : 13;
  static int get setMask => isArm64 ? 135 : 14;
  static int get makeSession => isArm64 ? 157 : 112;
  static int get duplicate => isArm64 ? 24 : 292;
  static int get execute => isArm64 ? 221 : 59;
  static int get waitForProcess => isArm64 ? 260 : 61;
  static int get openProcess => isArm64 ? 434 : 434;
  static int get makeCounter => isArm64 ? 19 : 290;
  static int get giveWay => isArm64 ? 124 : 24;
  static int get processors => isArm64 ? 123 : 204;
  static int get systemName => isArm64 ? 160 : 63;
  static int get sendFile => isArm64 ? 71 : 40;
  static int get makePoller => isArm64 ? 20 : 291;
  static int get controlPoller => isArm64 ? 21 : 233;
  static int get waitPoller => isArm64 ? 22 : 281;
  static int get poll => isArm64 ? 73 : 271;
  static int get write => isArm64 ? 64 : 1;
  static int get seek => isArm64 ? 62 : 8;
  static int get truncate => isArm64 ? 46 : 77;
  static int get synchronize => isArm64 ? 82 : 74;
  static int get synchronizePart => isArm64 ? 84 : 277;
  static int get control => isArm64 ? 25 : 72;
  static int get deviceControl => isArm64 ? 29 : 16;
  static int get status => isArm64 ? 80 : 5;
  static int get statusAt => isArm64 ? 79 : 262;
  static int get setTimes => isArm64 ? 88 : 280;
  static int get unlinkAt => isArm64 ? 35 : 263;
  static int get makeDirectoryAt => isArm64 ? 34 : 258;
  static int get renameAt => isArm64 ? 38 : 264;
  static int get symbolicLinkAt => isArm64 ? 36 : 266;
  static int get readLinkAt => isArm64 ? 78 : 267;
  static int get changeDirectory => isArm64 ? 49 : 80;
  static int get pipe => isArm64 ? 59 : 293;
  static int get socket => isArm64 ? 198 : 41;
  static int get connect => isArm64 ? 203 : 42;
  static int get accept => isArm64 ? 242 : 288;
  static int get bind => isArm64 ? 200 : 49;
  static int get listen => isArm64 ? 201 : 50;
  static int get socketName => isArm64 ? 204 : 51;
  static int get peerName => isArm64 ? 205 : 52;
  static int get setSocketOption => isArm64 ? 208 : 54;
  static int get getSocketOption => isArm64 ? 209 : 55;
  static int get shutdown => isArm64 ? 210 : 48;
  static int get sendTo => isArm64 ? 206 : 44;
  static int get receiveFrom => isArm64 ? 207 : 45;
  static int get sendMessage => isArm64 ? 211 : 46;
  static int get receiveMessage => isArm64 ? 212 : 47;
  static int get readDirectory => isArm64 ? 61 : 217;
  static int get makeNotifier => isArm64 ? 26 : 294;
  static int get map => isArm64 ? 222 : 9;
  static int get unmap => isArm64 ? 215 : 11;
  static int get remap => isArm64 ? 216 : 25;
  static int get makeMemoryFile => isArm64 ? 279 : 319;
  static int get addNotice => isArm64 ? 27 : 254;
}

/// The directory that relative paths start at, for the calls that take one.
const _linuxCurrentDirectory = -100;
