// Copyright (c) 2019, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

// TODO(bkonyi): refactor into io_resource_info.dart




































@pragma('vm:entry-point', !bool.fromEnvironment("dart.vm.product"))
abstract class _NetworkProfiling {
  // Http relative RPCs





  // Socket relative RPCs




  // WebSocket relative RPCs





  // TODO(zichangguo): This version number represents the version of service
  // extension of dart:io. Consider moving this out of web profiler class,
  // if more methods added to dart:io,
























  // Note this function only returns a `Future` because that is required by the
  // signature of `registerExtension`. We might be able to change the signature
  // of ServiceExtensionHandler to use `FutureOr` instead of `Future`.





































































  external static String getVersion() ;




}






























































































abstract class _SocketProfile {

  external static set enableSocketProfiling(bool enabled) ;









  external static bool get enableSocketProfiling ;




  external static String toJson() ;




  external static void collectNewSocket(
    int id,
    String type,
    InternetAddress addr,
    int port,
  ) ;


















  external static void collectStatistic(
    int id,
    _SocketProfileType type, [
    Object? object,
  ]) ;




























  external static String start() ;




  external static String pause() ;




  // clear the storage if _idToSocketStatistic has been initialized.
  external static String clear() ;



}

/// The [_SocketProfileType] is used as a parameter for
/// [_SocketProfile.collectStatistic] to determine the type of statistic.
enum _SocketProfileType {
  startTime,
  endTime,
  address,
  port,
  socketType,
  readBytes,
  writeBytes,
}

/// Socket statistic
class _SocketStatistic {
  final int id;
  final int startTime;
  int? endTime;
  final String address;
  final int port;
  final String socketType;
  int readBytes ;
  int writeBytes ;
  int? lastWriteTime;
  int? lastReadTime;

  _SocketStatistic(
    this.id, {
    required this.startTime,
    required this.socketType,
    required this.address,
    required this.port,
  });

  external Map<String, Object> toMap() ;




















}
