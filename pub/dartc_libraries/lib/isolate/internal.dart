/// All of `dart:isolate`, and what `dart:ffi` offers C of it.
library;

import 'dart:async';
import 'dart:convert' show jsonDecode, utf8;

import 'package:dartc_libraries/event_loop.dart';
import 'package:dartc_libraries/isolate/copies.dart';
import 'package:dartc_libraries/iterables/iterables.dart' show Rehashed;
import 'package:dartc_libraries/mailbox.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/threads.dart';
import 'package:dartc_libraries/typed_data/typed_data.dart';
import 'package:dartc_libraries/typed_data/views.dart' show bufferOf, bytesOf;

part 'blocks.dart';
part 'c_messages.dart';
part 'c_objects.dart';
part 'capability.dart';
part 'copying.dart';
part 'isolates.dart';
part 'life.dart';
part 'messages.dart';
part 'native_ports.dart';
part 'packages.dart';
part 'ports.dart';
part 'remote_error.dart';
part 'transferable.dart';
