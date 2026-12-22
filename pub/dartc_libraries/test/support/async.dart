import 'dart:async';

import 'package:dartc_libraries/event_loop.dart';

/// What [body] and all that it schedules report, in order.
List<Object?> run(void Function(void Function(Object? event) log) body) {
  final events = <Object?>[];
  body(events.add);
  runEventLoop();
  return events;
}

/// The result of the future that [make] makes, or its error in a list.
Object? result<T>(Future<T> Function() make) => run(
  (log) => make().then<void>(log, onError: (Object error) => log([error])),
).single;

/// The events of the stream that [make] makes, with errors in lists and
/// 'done'.
List<Object?> events<T>(Stream<T> Function() make) => run(
  (log) => make().listen(
    log,
    onError: (Object error) => log([error]),
    onDone: () => log('done'),
  ),
);
