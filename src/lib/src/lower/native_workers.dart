import 'package:dartc_compiler/heap.dart'
    show InboxMessage, MessageCopies, NativeInbox;
import 'package:dartc_compiler/lir.dart';

import 'c_objects.dart';
import 'code.dart';
import 'system.dart';

const nativePortWorkerSymbol = '.nativePortWorker';

/// Starts a thread for the native port of [inbox], whose lock is held and
/// which has a message, unless one of its threads waits, or it has as many
/// as it may. If none can start, the next message tries again.
void startWorker(Code code, LirValue inbox) {
  final zero = code.number(0), one = code.number(1);
  final condition = code.at(inbox, NativeInbox.condition);
  final idle = code.load(.i64, inbox, NativeInbox.idle);
  code.when(code.compare(.ne, idle, zero), () {
    code.add(callSystem('pthread_cond_signal', [condition]));
  });
  final workers = code.load(.i64, inbox, NativeInbox.workers);
  final most = code.load(.i64, inbox, NativeInbox.maxWorkers);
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
    final thread = code.at(inbox, NativeInbox.thread);
    final function = code.load(.ptr, inbox, NativeInbox.workerFunction);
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
        ..store(
          .i64,
          inbox,
          code.binary(.add, workers, one),
          NativeInbox.workers,
        )
        ..add(callSystem('pthread_detach', [code.load(.i64, thread)]));
    });
  });
}

/// Frees the inbox of a closed native port, whose lock is held and which has
/// no threads, and the messages that are left.
void freeInbox(Code code, LirValue inbox) {
  final first = code.load(.ptr, inbox, NativeInbox.first);
  code.whileNotZero(first, (message) {
    final next = code.load(.ptr, message);
    final copies = code.load(.ptr, message, InboxMessage.data);
    freeCopies(code, copies, wasPosted: true);
    code.add(callSystem('free', [message]));
    return next;
  });
  code
    ..add(callSystem('pthread_mutex_unlock', [inbox]))
    ..add(callSystem('pthread_mutex_destroy', [inbox]))
    ..add(
      callSystem('pthread_cond_destroy', [
        code.at(inbox, NativeInbox.condition),
      ]),
    )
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
    code.compare(.eq, code.load(.i64, inbox, NativeInbox.first), zero),
    code.compare(.eq, code.load(.i64, inbox, NativeInbox.closed), zero),
  );
  code.when(idle, () {
    final count = code.load(.i64, inbox, NativeInbox.idle);
    code.store(.i64, inbox, code.binary(.add, count, one), NativeInbox.idle);
    code.add(
      callSystem('pthread_cond_wait', [
        code.at(inbox, NativeInbox.condition),
        inbox,
      ]),
    );
    final after = code.load(.i64, inbox, NativeInbox.idle);
    code.store(.i64, inbox, code.binary(.sub, after, one), NativeInbox.idle);
  });
  code.block.end(Branch(idle, LirEdge(wait), LirEdge(check)));
  code.blocks.add(check);
  code.block = check;
  code.leaveIf(code.load(.i64, inbox, NativeInbox.closed), (code) {
    final left = code.binary(
      .sub,
      code.load(.i64, inbox, NativeInbox.workers),
      one,
    );
    code.store(.i64, inbox, left, NativeInbox.workers);
    code.leaveIf(code.compare(.eq, left, zero), (code) {
      freeInbox(code, inbox);
      code.block.end(Return(code.at(zero)));
    });
    code
      ..add(callSystem('pthread_mutex_unlock', [inbox]))
      ..block.end(Return(code.at(zero)));
  });
  final message = code.load(.ptr, inbox, NativeInbox.first);
  final next = code.load(.i64, message);
  code.store(.i64, inbox, next, NativeInbox.first);
  code.when(code.compare(.eq, next, zero), () {
    code.store(.i64, inbox, zero, NativeInbox.last);
  });
  code.add(callSystem('pthread_mutex_unlock', [inbox]));
  final copies = code.load(.ptr, message, InboxMessage.data);
  final handler = code.load(.i64, inbox, NativeInbox.handler);
  final port = code.load(.i64, inbox, NativeInbox.number);
  final root = code.load(.ptr, copies, MessageCopies.root);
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
