// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of dart._http;

/// Collects and manages WebSocket profiling information for DevTools.
abstract final class WebSocketProfiler {



  external static _WebSocketProfileData? startConnection(
    int connectionId,
    Uri uri, {
    String? protocol,
  }) ;


























  /// Returns a profiled connection by ID.
  external static _WebSocketProfileData? getConnection(String id) ;



  /// Removes all stored connections.
  external static void clear() ;



  /// Serializes all WebSocket profile references.
  /// Serializes all WebSocket profile references.
  external static List<Map<String, Object?>> serializeConnections(int? updatedSince) ;








}

/// Current lifecycle state of a WebSocket.
enum _WebSocketConnectionState { connecting, open, closing, closed, error }

/// Represents one event occurring during a WebSocket lifetime.
class _WebSocketProfileEvent {
  _WebSocketProfileEvent({
    required this.name,
    this.arguments,
    this.frameNumber,
    this.direction,
    this.opcode,
    this.payloadSize,
    this.errorType,
    this.errorMessage,
  });

  final int timestamp ;
  final String name;
  final int? frameNumber;
  final String? direction;
  final String? opcode;
  final int? payloadSize;
  final String? errorType;
  final String? errorMessage;
  final Map<String, Object?>? arguments;

  external Map<String, Object?> toJson() ;














}

/// Stores profiling information for a single WebSocket connection.
class _WebSocketProfileData {



  _WebSocketProfileData({
    required this.id,
    required this.uri,
    required this.protocol,
  })  ;



  /// Unique identifier.
  final String id;

  /// VM isolate owning this connection.
  static final String isolateId ;

  /// Remote endpoint.
  final Uri uri;

  /// Negotiated protocol.
  final String? protocol;

  /// Lifecycle state.
  _WebSocketConnectionState state ;

  /// Connection timestamps.
  final int connectTimestamp;

  int? openTimestamp;
  int? closeTimestamp;

  /// Traffic statistics.
  int bytesSent ;
  int bytesReceived ;
  int framesSent ;
  int framesReceived ;

  int pingCount ;
  int pongCount ;

  /// Close information.
  int? closeCode;
  String? closeReason;

  /// Error description.
  String? error;

  /// Last update timestamp.
  external int get lastUpdateTime ;


  /// Event history.
  final List<_WebSocketProfileEvent> events ;

  // Lifecycle
  external void connectionOpened() ;
















  external void finishConnection({
    required _WebSocketTrafficDirection direction,
    int? closeCode,
    String? reason,
  }) ;





















  external void finishWithError(Object error) ;
















  // Traffic
  external void recordSend({required int payloadSize, required int opcode}) ;






















  external void recordReceive({required int payloadSize, required int opcode}) ;






















  external void recordPing({
    int payloadSize = 0,
    required _WebSocketTrafficDirection direction,
  }) ;
















  external void recordPong({
    int payloadSize = 0,
    required _WebSocketTrafficDirection direction,
  }) ;
















  // Events
  external void recordEvent(
    String name, {
    Map<String, Object?>? arguments,
    int? frameNumber,
    String? direction,
    String? opcode,
    int? payloadSize,
    String? errorType,
    String? errorMessage,
  }) ;





















  // Serialization
  external Map<String, Object?> toJson({bool ref = false}) ;










































}
