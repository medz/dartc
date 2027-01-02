/// The event of `epoll` on ARM64, where its data is at 8.
library;

import 'dart:ffi';

/// What `epoll_pwait` tells of a file, and [data] to know it by. In C that is a
/// union, mostly with the number of the file.
// ignore: use_primary_constructors
final class EpollEvent extends Struct {
  @Uint32()
  external int events;
  @Uint64()
  external int data;
}
