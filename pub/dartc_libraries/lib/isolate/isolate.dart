/// Isolates, which share no memory that a program can change, and the ports
/// through which they send each other copies of objects.
library dart.isolate;

import 'dart:async';
import 'dart:convert' show jsonDecode, utf8;

import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/iterables/iterables.dart' show HashTable;
import 'package:dartc_libraries/mailbox.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/typed_data/views.dart'
    show ByteBuffer, TypedData, bufferOf, bytesOf;

part 'capability.dart';
part 'copying.dart';
part 'isolates.dart';
part 'life.dart';
part 'messages.dart';
part 'packages.dart';
part 'ports.dart';
part 'remote_error.dart';
part 'transferable.dart';
