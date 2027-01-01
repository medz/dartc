import 'dart:async';

import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  for (final MapEntry(key: result, value: orders) in _orders.entries) {
    group('onCancel $result,', () {
      for (final MapEntry(key: steps, value: order) in orders.entries) {
        final (single, singleSync, broadcast, broadcastSync) = order;
        test(steps, () {
          String seen({required bool isBroadcast, required bool isSync}) =>
              _seen(steps, _results[result]!, isBroadcast, isSync).join(' ');
          expect(seen(isBroadcast: false, isSync: false), single);
          expect(seen(isBroadcast: false, isSync: true), singleSync);
          expect(seen(isBroadcast: true, isSync: false), broadcast);
          expect(seen(isBroadcast: true, isSync: true), broadcastSync);
        });
      }
    });
  }
}

/// What `onCancel` does once it has reported that it runs.
final _results = <String, FutureOr<void> Function()>{
  'returns': () {},
  'waits': () => Future<void>.delayed(Duration.zero),
  'throws': () => throw 'failed',
};

/// What comes after the steps of a program, in order: for a controller with
/// one listener, such a synchronous one, and the same two for broadcasts.
const _orders = <String, Map<String, (String, String, String, String)>>{
  'returns': {
    'close': ('', '', 'close', 'close'),
    'done close': ('', '', 'done close', 'done close'),
    'listen close': (
      'onCancel onDone close',
      'onCancel onDone close',
      'onCancel onDone close',
      'onDone onCancel close',
    ),
    'close listen': (
      'onCancel onDone close',
      'onCancel onDone close',
      'close onDone',
      'close onDone',
    ),
    'listen cancel': (
      'onCancel cancel',
      'onCancel cancel',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen done cancel': (
      'onCancel done cancel',
      'onCancel done cancel',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen cancel done': (
      'onCancel cancel done',
      'onCancel cancel done',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen cancel close': (
      'onCancel cancel close',
      'onCancel cancel close',
      'onCancel cancel close',
      'onCancel cancel close',
    ),
    'listen close cancel': (
      'onCancel close cancel',
      'onCancel onDone close cancel',
      'onCancel close cancel',
      'onDone onCancel close cancel',
    ),
    'listen done close cancel': (
      'onCancel done close cancel',
      'onCancel onDone done close cancel',
      'onCancel done close cancel',
      'onDone onCancel done close cancel',
    ),
    'listen pause close': ('', '', '', ''),
    'listen pause close cancel': (
      'onCancel close cancel',
      'onCancel close cancel',
      'onCancel close cancel',
      'onCancel close cancel',
    ),
    'listen addStream cancel': (
      'onCancel cancel addStream',
      'onCancel cancel addStream',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen addStream done cancel': (
      'onCancel cancel addStream done',
      'onCancel cancel addStream done',
      'onCancel cancel',
      'onCancel cancel',
    ),
  },
  'waits': {
    'listen close': (
      'onCancel onDone close',
      'onCancel close onDone',
      'onCancel onDone close',
      'onDone onCancel close',
    ),
    'listen cancel': (
      'onCancel cancel',
      'onCancel cancel',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen done cancel': (
      'onCancel cancel done',
      'onCancel cancel done',
      'onCancel cancel',
      'onCancel cancel',
    ),
    'listen cancel close': (
      'onCancel close cancel',
      'onCancel close cancel',
      'onCancel cancel close',
      'onCancel cancel close',
    ),
    'listen close cancel': (
      'onCancel cancel close',
      'onCancel close cancel',
      'onCancel close cancel',
      'onDone onCancel close cancel',
    ),
    'listen done close cancel': (
      'onCancel cancel done close',
      'onCancel cancel done close',
      'onCancel done close cancel',
      'onDone onCancel done close cancel',
    ),
    'listen pause close cancel': (
      'onCancel cancel close',
      'onCancel cancel close',
      'onCancel close cancel',
      'onCancel close cancel',
    ),
    'listen addStream cancel': (
      'onCancel addStream cancel',
      'onCancel addStream cancel',
      'onCancel cancel',
      'onCancel cancel',
    ),
  },
  'throws': {
    'listen close': (
      'onCancel onDone uncaught failed close',
      'onCancel onDone uncaught failed close',
      'onCancel uncaught failed onDone close',
      'onDone onCancel uncaught failed close',
    ),
    'listen cancel': (
      'onCancel cancel failed',
      'onCancel cancel failed',
      'onCancel uncaught failed cancel',
      'onCancel uncaught failed cancel',
    ),
    'listen cancel close': (
      'onCancel cancel failed close',
      'onCancel cancel failed close',
      'onCancel uncaught failed cancel close',
      'onCancel uncaught failed cancel close',
    ),
    'listen close cancel': (
      'onCancel cancel failed close',
      'onCancel uncaught failed cancel failed close',
      'onCancel uncaught failed close cancel',
      'onDone onCancel uncaught failed close cancel',
    ),
    'listen addStream cancel': (
      'onCancel cancel failed addStream',
      'onCancel cancel failed addStream',
      'onCancel uncaught failed cancel',
      'onCancel uncaught failed cancel',
    ),
  },
};

/// The events after [steps]. Each that has a future reports its end.
List<Object?> _seen(
  String steps,
  FutureOr<void> Function() end,
  bool isBroadcast,
  bool isSync,
) => run((log) {
  FutureOr<void> onCancel() {
    log('onCancel');
    return end();
  }

  runZonedGuarded(() {
    final controller = isBroadcast
        ? StreamController<int>.broadcast(onCancel: onCancel, sync: isSync)
        : StreamController<int>(onCancel: onCancel, sync: isSync);
    late StreamSubscription<int> subscription;
    for (final step in steps.split(' ')) {
      Future<void>? future;
      switch (step) {
        case 'listen':
          final stream = controller.stream;
          subscription = stream.listen(log, onDone: () => log('onDone'));
        case 'pause':
          subscription.pause();
        case 'addStream':
          future = controller.addStream(StreamController<int>().stream);
        case 'done':
          future = controller.done;
        case 'close':
          future = controller.close();
        case 'cancel':
          future = subscription.cancel();
      }
      future?.then(
        (_) => log(step),
        onError: (Object error) => log('$step $error'),
      );
    }
  }, (error, _) => log('uncaught $error'));
});
