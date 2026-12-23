part of 'system.dart';

// The functions of `<android/multinetwork.h>`, which is not part of the C
// library.

final _android = DynamicLibrary.open('libandroid.so');
final _ask = _android
    .lookupFunction<
      Int32 Function(Uint64, IntPtr, Int32, Int32, Uint32),
      int Function(int, int, int, int, int)
    >('android_res_nquery');
final _result = _android
    .lookupFunction<
      Int32 Function(Int32, IntPtr, IntPtr, UintPtr),
      int Function(int, int, int, int)
    >('android_res_nresult');
final _cancel = _android
    .lookupFunction<Void Function(Int32), void Function(int)>(
      'android_res_cancel',
    );

/// Asks the service of Android, which knows how each network resolves names.
/// It has no file that names the servers.
final class _NetworkQuery(String name, final int _type) extends NameQuery {
  this : super._() {
    const anyNetwork = 0, internet = 1;
    final text = toCString(name);
    file = _ask(anyNetwork, addressOf(text), internet, _type, 0);
    if (file < 0) {
      failure = NameQuery._noAnswer;
      isOver = true;
    }
  }

  @override
  int file = -1;

  @override
  bool get awaitsWriting => false;

  @override
  int get nanosecondsLeft => -1;

  /// The function that reads the answer also closes the file.
  @override
  void proceed() {
    const most = 8192, noSuchName = 3;
    final code = Bytes(4), answer = Bytes(most);
    final length = _result(file, addressOf(code), addressOf(answer), most);
    file = -1;
    final status = code.getInt32(0);
    final isRead =
        length >= 0 &&
        (status == noSuchName ||
            status == 0 && _readRecords(answer, length, _type));
    if (!isRead) failure = NameQuery._noAnswer;
    _finish();
  }

  @override
  void close() {
    if (file >= 0) _cancel(file);
    file = -1;
  }
}
