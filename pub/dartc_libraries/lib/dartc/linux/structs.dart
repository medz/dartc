// A struct is never made with a constructor.
// ignore_for_file: use_primary_constructors

part of '../linux.dart';

final class Timespec extends Struct {
  @Int64()
  external int tv_sec;
  @Int64()
  external int tv_nsec;
}

final class Itimerspec extends Struct {
  external Timespec it_interval;
  external Timespec it_value;
}

/// The port and the address have their highest byte first.
final class SockaddrIn extends Struct {
  @Uint16()
  external int sin_family;
  @Uint16()
  external int sin_port;
  @Uint32()
  external int sin_addr;
  @Uint64()
  external int sin_zero;
}

/// The port has its highest byte first.
final class SockaddrIn6 extends Struct {
  @Uint16()
  external int sin6_family;
  @Uint16()
  external int sin6_port;
  @Uint32()
  external int sin6_flowinfo;
  @Array(16)
  external Array<Uint8> sin6_addr;
  @Uint32()
  external int sin6_scope_id;
}

final class SockaddrUn extends Struct {
  @Uint16()
  external int sun_family;
  @Array(108)
  external Array<Uint8> sun_path;
}

/// What a file of [signalfd4] gives for each signal.
final class SignalfdSiginfo extends Struct {
  @Uint32()
  external int ssi_signo;
  @Int32()
  external int ssi_errno;
  @Int32()
  external int ssi_code;
  @Uint32()
  external int ssi_pid;
  @Uint32()
  external int ssi_uid;
  @Int32()
  external int ssi_fd;
  @Uint32()
  external int ssi_tid;
  @Uint32()
  external int ssi_band;
  @Uint32()
  external int ssi_overrun;
  @Uint32()
  external int ssi_trapno;
  @Int32()
  external int ssi_status;
  @Int32()
  external int ssi_int;
  @Uint64()
  external int ssi_ptr;
  @Uint64()
  external int ssi_utime;
  @Uint64()
  external int ssi_stime;
  @Uint64()
  external int ssi_addr;
  @Array(48)
  // ignore: unused_field
  external Array<Uint8> _pad;
}

final class StatxTimestamp extends Struct {
  @Int64()
  external int tv_sec;
  @Uint32()
  external int tv_nsec;
}

final class Statx extends Struct {
  @Uint32()
  external int stx_mask;
  @Uint32()
  external int stx_blksize;
  @Uint64()
  external int stx_attributes;
  @Uint32()
  external int stx_nlink;
  @Uint32()
  external int stx_uid;
  @Uint32()
  external int stx_gid;
  @Uint16()
  external int stx_mode;
  @Uint64()
  external int stx_ino;
  @Uint64()
  external int stx_size;
  @Uint64()
  external int stx_blocks;
  @Uint64()
  external int stx_attributes_mask;
  external StatxTimestamp stx_atime;
  external StatxTimestamp stx_btime;
  external StatxTimestamp stx_ctime;
  external StatxTimestamp stx_mtime;
  @Uint32()
  external int stx_rdev_major;
  @Uint32()
  external int stx_rdev_minor;
  @Uint32()
  external int stx_dev_major;
  @Uint32()
  external int stx_dev_minor;
  @Uint64()
  external int stx_mnt_id;
  @Uint32()
  external int stx_dio_mem_align;
  @Uint32()
  external int stx_dio_offset_align;
  @Array(12)
  // ignore: unused_field
  external Array<Uint64> _spare;
}
