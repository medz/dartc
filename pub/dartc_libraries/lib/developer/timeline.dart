part of 'developer.dart';

typedef TimelineSyncFunction<T> = T Function();
typedef TimelineAsyncFunction = Future Function();

var _flows = 0;
var _tasks = 0;

/// Ties operations of the timeline together by an id.
final class Flow._(final int id) {
  static Flow begin({int? id}) => ._(id ?? _flows++);
  static Flow step(int id) => ._(id);
  static Flow end(int id) => ._(id);
}

abstract final class Timeline() {
  static void startSync(String name, {Map? arguments, Flow? flow}) {}
  static void finishSync() {}
  static void instantSync(String name, {Map? arguments}) {}

  static T timeSync<T>(
    String name,
    TimelineSyncFunction<T> function, {
    Map? arguments,
    Flow? flow,
  }) => function();

  static int get now => monotonicNanoseconds() ~/ 1000;
}

final class TimelineTask {
  new({TimelineTask? parent, String? filterKey}) : _id = _tasks++;

  new withTaskId(int taskId, {String? filterKey}) : _id = taskId;

  final int _id;

  /// How many operations have not finished.
  var _open = 0;

  void start(String name, {Map? arguments}) => _open++;

  void instant(String name, {Map? arguments}) {}

  void finish({Map? arguments}) {
    if (_open == 0) throw StateError('No operation of the task has started');
    _open--;
  }

  int pass() {
    if (_open > 0) {
      throw StateError('The task has operations that did not finish');
    }
    return _id;
  }
}
