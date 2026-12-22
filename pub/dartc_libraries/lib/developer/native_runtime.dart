part of 'developer.dart';

enum TimelineRecorder() {
  perfetto,
  chrome,
  systrace,
}

enum TimelineStream() {
  api,
  compiler,
  compilerVerbose,
  dart,
  debugger,
  embedder,
  gc,
  isolate,
  microtask,
  vm,
}

abstract final class NativeRuntime() {
  static String? get buildId => null;

  static void writeHeapSnapshotToFile(String filepath) =>
      throw UnsupportedError('A compiled program writes no heap snapshot');

  static void streamTimelineTo(
    TimelineRecorder recorder, {
    String? path,
    List<TimelineStream> streams = const [
      TimelineStream.dart,
      TimelineStream.gc,
    ],
    bool enableProfiler = false,
    Duration samplingInterval = const Duration(microseconds: 1000),
  }) => throw UnsupportedError('A compiled program records no timeline');

  static void stopStreamingTimeline() {}
}
