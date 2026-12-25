/// Files, processes, sockets and the network.
library dart.io;

import 'dart:async';
import 'dart:collection' show MapBase, UnmodifiableMapBase;
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_libraries/bytes.dart';
import 'package:dartc_libraries/changes/changes.dart';
import 'package:dartc_libraries/compression/compression.dart';
import 'package:dartc_libraries/digests.dart' as digests;
import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/primitives.dart'
    hide isArm64, isDarwin, isMobile, isWindows;
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/tls/tls.dart';
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart' hide sleep;
import 'package:dartc_libraries/system/system.dart'
    as system
    show environment, remoteAddress, sendMessage, sleep;
import 'package:dartc_libraries/primitives.dart'
    as system
    show isArm64, isDarwin, isMobile, isWindows;

export 'dart:typed_data' show BytesBuilder;

part 'addresses.dart';
part 'common.dart';
part 'connecting.dart';
part 'cookies.dart';
part 'datagrams.dart';
part 'directory.dart';
part 'entities.dart';
part 'events.dart';
part 'file.dart';
part 'http_calls.dart';
part 'header_fields.dart';
part 'http_client.dart';
part 'http_client_connection.dart';
part 'http_connection.dart';
part 'http_credentials.dart';
part 'http_date.dart';
part 'http_exchange.dart';
part 'http_headers.dart';
part 'http_outgoing.dart';
part 'http_overrides.dart';
part 'http_proxies.dart';
part 'http_requesting.dart';
part 'http_server.dart';
part 'http_serving.dart';
part 'http_sessions.dart';
part 'http_status.dart';
part 'http_values.dart';
part 'input.dart';
part 'link.dart';
part 'output.dart';
part 'overrides.dart';
part 'paths.dart';
part 'pipe.dart';
part 'platform.dart';
part 'process.dart';
part 'random_access.dart';
part 'raw_secure_socket.dart';
part 'secure_server_sockets.dart';
part 'secure_sockets.dart';
part 'security_context.dart';
part 'signal.dart';
part 'sink.dart';
part 'server_sockets.dart';
part 'socket.dart';
part 'socket_events.dart';
part 'socket_messages.dart';
part 'sockets.dart';
part 'stdio.dart';
part 'steps.dart';
part 'synchronous_socket.dart';
part 'system_encoding.dart';
part 'web_socket.dart';
part 'web_socket_connection.dart';
part 'web_socket_deflate.dart';
part 'web_socket_frames.dart';
part 'web_socket_handshake.dart';
part 'zlib.dart';
