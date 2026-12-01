import 'package:dartc_compiler/lir.dart';

import 'c_objects.dart';
import 'code.dart';
import 'system.dart';

// The inbox of a native port: a lock, what its threads wait on, its first and
// last message, its handler, its number, whether it is closed, a place for a
// new thread, how many threads it has, how many of those wait, how many it
// may have (any number if not above 0) and the function of its threads.
const nativeCondition = 64, nativeFirst = 128, nativeLast = 136;
const nativeHandler = 144, nativeNumber = 152, nativeClosed = 160;
const nativeThread = 168, nativeWorkers = 176, nativeIdle = 184;
const nativeMaxWorkers = 192, nativeWorkerFunction = 200;
const nativeInboxBytes = 208;

/// Where a message in an inbox has its data.
const messageData = 16;

const nativePortWorkerSymbol = '.nativePortWorker';

/// Starts a thread for the native port of [inbox], whose lock is held and
/// which has a message, unless one of its threads waits, or it has as many
/// as it may. If none can start, the next message tries again.
void startWorker(Code code, LirValue inbox) {
  final zero = code.number(0), one = code.number(1);
  final condition = code.at(inbox, nativeCondition);
  final idle = code.load(.i64, inbox, nativeIdle);
  code.when(code.compare(.ne, idle, zero), () {
    code.add(callSystem('pthread_cond_signal', [condition]));
  });
  final workers = code.load(.i64, inbox, nativeWorkers);
  final most = code.load(.i64, inbox, nativeMaxWorkers);
  final may = code.binary(
    .and,
    code.compare(.eq, idle, zero),
    code.binary(
      .or,
      code.compare(.le, most, zero),
      code.compare(.lt, workers, most),
    ),
  );
  code.when(may, () {
    final thread = code.at(inbox, nativeThread);
    final function = code.load(.ptr, inbox, nativeWorkerFunction);
    final failed = code.add(
      callSystem('pthread_create', [
        thread,
        code.at(zero),
        function,
        code.at(inbox),
      ]),
    );
    final low = code.binary(.and, failed, code.number(0xffffffff));
    code.when(code.compare(.eq, low, zero), () {
      code
        ..store(.i64, inbox, code.binary(.add, workers, one), nativeWorkers)
        ..add(callSystem('pthread_detach', [code.load(.i64, thread)]));
    });
  });
}

/// Frees the inbox of a closed native port, whose lock is held and which has
/// no threads, and the messages that are left.
void freeInbox(Code code, LirValue inbox) {
  final first = code.load(.ptr, inbox, nativeFirst);
  code.whileNotZero(first, (message) {
    final next = code.load(.ptr, message);
    final copies = code.load(.ptr, message, messageData);
    freeCopies(code, copies, wasPosted: true);
    code.add(callSystem('free', [message]));
    return next;
  });
  code
    ..add(callSystem('pthread_mutex_unlock', [inbox]))
    ..add(callSystem('pthread_mutex_destroy', [inbox]))
    ..add(callSystem('pthread_cond_destroy', [code.at(inbox, nativeCondition)]))
    ..add(callSystem('free', [inbox]));
}

/// A thread of a native port, given its inbox: it gives messages to the
/// handler until the port is closed. The last thread then frees the inbox and
/// what is left.
LirFunction nativePortWorker() {
  final code = Code([.ptr]);
  final inbox = code.parameters.single, zero = code.number(0);
  final one = code.number(1);
  final head = LirBlock();
  code.block.end(Jump(LirEdge(head)));
  code.blocks.add(head);
  code.block = head;
  code.add(callSystem('pthread_mutex_lock', [inbox]));
  final wait = LirBlock(), check = LirBlock();
  code.block.end(Jump(LirEdge(wait)));
  code.blocks.add(wait);
  code.block = wait;
  final idle = code.binary(
    .and,
    code.compare(.eq, code.load(.i64, inbox, nativeFirst), zero),
    code.compare(.eq, code.load(.i64, inbox, nativeClosed), zero),
  );
  code.when(idle, () {
    final count = code.load(.i64, inbox, nativeIdle);
    code.store(.i64, inbox, code.binary(.add, count, one), nativeIdle);
    code.add(
      callSystem('pthread_cond_wait', [code.at(inbox, nativeCondition), inbox]),
    );
    final after = code.load(.i64, inbox, nativeIdle);
    code.store(.i64, inbox, code.binary(.sub, after, one), nativeIdle);
  });
  code.block.end(Branch(idle, LirEdge(wait), LirEdge(check)));
  code.blocks.add(check);
  code.block = check;
  code.leaveIf(code.load(.i64, inbox, nativeClosed), (code) {
    final left = code.binary(.sub, code.load(.i64, inbox, nativeWorkers), one);
    code.store(.i64, inbox, left, nativeWorkers);
    code.leaveIf(code.compare(.eq, left, zero), (code) {
      freeInbox(code, inbox);
      code.block.end(Return(code.at(zero)));
    });
    code
      ..add(callSystem('pthread_mutex_unlock', [inbox]))
      ..block.end(Return(code.at(zero)));
  });
  final message = code.load(.ptr, inbox, nativeFirst);
  final next = code.load(.i64, message);
  code.store(.i64, inbox, next, nativeFirst);
  code.when(code.compare(.eq, next, zero), () {
    code.store(.i64, inbox, zero, nativeLast);
  });
  code.add(callSystem('pthread_mutex_unlock', [inbox]));
  final copies = code.load(.ptr, message, messageData);
  final handler = code.load(.i64, inbox, nativeHandler);
  final port = code.load(.i64, inbox, nativeNumber);
  final root = code.load(.ptr, copies, messageRoot);
  hideExternal(code, copies, hide: true);
  code.add(
    CallIndirect(code.at(handler), LirSignature([.i64, .ptr]), [port, root]),
  );
  hideExternal(code, copies, hide: false);
  freeCopies(code, copies, wasPosted: true, delivered: true);
  code.add(callSystem('free', [message]));
  code.block.end(Jump(LirEdge(head)));
  return code.function(nativePortWorkerSymbol, LirSignature([.ptr], .ptr));
}
