/// Tells of changes in the file system: with the events of macOS, with inotify
/// on Linux and with the changes of a directory on Windows.
library;

import 'dart:ffi';

import 'package:dartc_libraries/event_loop.dart' show runTasks;
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/core_foundation.dart' as cf;
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart';

part 'file_events.dart';
part 'notices.dart';
part 'run_loop.dart';
part 'windows_notices.dart';

enum ChangeKind() {
  create,
  content,
  attributes,
  delete,
  move,
}

/// What happened to the file or directory at [path], which is relative to what
/// is watched and empty for that itself.
final class const Change(
  final ChangeKind kind,
  final String path, {
  required final bool isDirectory,

  /// Where it is after a move, if that is known.
  final String? destination,
});

/// Whoever wants to know of changes.
abstract class ChangeListener() {
  void onChange(Change change);

  /// What was watched is gone.
  void onEnd();
}

/// The error code of the system for what cannot be watched.
final class const WatchFailure(final int code);

/// Watches the file or directory at [path] for [listener] until the function
/// that it gives is called, or until the listener hears of the end.
///
/// [isRecursive] asks for the changes within the directories of a directory,
/// which Linux does not tell. Windows only watches directories.
void Function() watchChanges(
  Bytes path,
  ChangeListener listener, {
  required bool isRecursive,
}) {
  final status = FileStatus.ofPath(path, followsLinks: true);
  if (status == null) throw const WatchFailure(ErrorCode.noFile);
  final isDirectory = status.kind == .directory;
  if (isWindows) {
    if (!isDirectory) throw WatchFailure(ErrorCode.noDirectory);
    return _DirectoryNotifier(
      listener,
      path,
      _checked(openDirectoryChanges(path, isRecursive: isRecursive)),
    ).stop;
  }
  return isDarwin
      ? _EventStream(
          listener,
          _resolved(path),
          isDirectory: isDirectory,
          isRecursive: isRecursive,
        ).stop
      : _Notifier(
          listener,
          path,
          _checked(openNotifier(path)),
          isDirectory: isDirectory,
        ).stop;
}

int _checked(int result) => result < 0 ? throw WatchFailure(-result) : result;

String _resolved(Bytes path) {
  final (text, length) = resolvePath(path);
  return textOf(text, 0, _checked(length));
}
