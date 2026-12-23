// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

// Read the file in blocks of size 64k.


// The maximum number of bytes to read in a single call to `read`.
//
// On Windows and macOS, it is an error to call
// `read/_read(fildes, buf, nbyte)` with `nbyte >= INT_MAX`.
//
// The POSIX specification states that the behavior of `read` is
// implementation-defined if `nbyte > SSIZE_MAX`. On Linux, the `read` will
// transfer at most 0x7ffff000 bytes and return the number of bytes actually.
// transfered.
//
// A smaller value has the advantage of:
// 1. making vm-service clients (e.g. debugger) more responsive
// 2. reducing memory overhead (since `readInto` copies memory)
//
// A bigger value reduces the number of system calls.
 // 16MB.

class _FileStream extends Stream<List<int>> {
  // Stream controller.


  // Information about the underlying file.
  String? _path;


  int? _end;


  // Has the stream been paused or unsubscribed?


  // Is there a read currently in progress?





  _FileStream(this._path, int? position, this._end) ;

  _FileStream.forStdin() ;

  _FileStream.forRandomAccessFile(RandomAccessFile f)

;

  external StreamSubscription<Uint8List> listen(
    void onData(Uint8List event)?, {
    Function? onError,
    void onDone()?,
    bool? cancelOnError,
  }) ;















































































































































}

class _FileStreamConsumer implements StreamConsumer<List<int>> {



  _FileStreamConsumer(File file, FileMode mode)

;

  _FileStreamConsumer._fromStdio(int fd)
    ;

  _FileStreamConsumer.fromRandomAccessFile(RandomAccessFile f)
    ;

  external Future<File?> addStream(Stream<List<int>> stream) ;
































  external Future<File?> close() ;

}

// Class for encapsulating the native implementation of files.
class _File extends FileSystemEntity implements File {
  final String _path;


  _File(this._path) ;

  _File.fromRawPath(Uint8List rawPath)

;

  external String get path ;

  // WARNING:
  // Calling this function will increase the reference count on the native
  // namespace object. It should only be called to pass the pointer to the
  // IOService, which will decrement the reference count when it is finished
  // with it.







  external Future<bool> exists() ;










  external bool existsSync() ;





  external File get absolute ;

  external Future<File> create({bool recursive = false, bool exclusive = false}) ;

































  external void createSync({bool recursive = false, bool exclusive = false}) ;































  external Future<File> rename(String newPath) ;


























  external File renameSync(String newPath) ;





  external Future<File> copy(String newPath) ;
















  external File copySync(String newPath) ;





  external Future<RandomAccessFile> open({FileMode mode = FileMode.read}) ;



















  external Future<int> length() ;











  external int lengthSync() ;





  external Future<DateTime> lastAccessed() ;











  external DateTime lastAccessedSync() ;





  external Future setLastAccessed(DateTime time) ;

















  external void setLastAccessedSync(DateTime time) ;











  external Future<DateTime> lastModified() ;















  external DateTime lastModifiedSync() ;





  external Future setLastModified(DateTime time) ;

















  external void setLastModifiedSync(DateTime time) ;













  external RandomAccessFile openSync({FileMode mode = FileMode.read}) ;






















  external Stream<List<int>> openRead([int? start, int? end]) ;



  external IOSink openWrite({FileMode mode = FileMode.write, Encoding encoding = utf8}) ;










  external Future<Uint8List> readAsBytes() ;

























































  external Uint8List readAsBytesSync() ;



















































  external Future<String> readAsString({Encoding encoding = utf8}) ;


  external String readAsStringSync({Encoding encoding = utf8}) ;


  external Future<List<String>> readAsLines({Encoding encoding = utf8}) ;


  external List<String> readAsLinesSync({Encoding encoding = utf8}) ;


  external Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) ;











  external void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) ;









  external Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) ;







  external void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) ;



  external String toString() ;

  external static throwIfError(Object result, String msg, String path) ;




}

abstract class _RandomAccessFileOps {
  external factory _RandomAccessFileOps._(int pointer);


  int get fd;
  int close();
  readByte();
  read(int bytes);
  readInto(List<int> buffer, int start, int? end);
  writeByte(int value);
  writeFrom(List<int> buffer, int start, int? end);
  position();
  setPosition(int position);
  truncate(int length);
  length();
  flush();
  lock(int lock, int start, int end);
}

@pragma("vm:entry-point")
class _RandomAccessFile implements RandomAccessFile {


  final String path;






  @pragma("vm:entry-point")
  _RandomAccessFile(int pointer, this.path)
     ;





























  external Future<void> close() ;











  external void closeSync() ;









  external Future<int> readByte() ;







  external int readByteSync() ;









  external Future<Uint8List> read(int bytes) ;








  external Uint8List readSync(int bytes) ;









  external Future<int> readInto(List<int> buffer, [int start = 0, int? end]) ;
















  external int readIntoSync(List<int> buffer, [int start = 0, int? end]) ;













  external Future<RandomAccessFile> writeByte(int value) ;







  external int writeByteSync(int value) ;









  external Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) ;























  external void writeFromSync(List<int> buffer, [int start = 0, int? end]) ;





















  external Future<RandomAccessFile> writeString(
    String string, {
    Encoding encoding = utf8,
  }) ;




  external void writeStringSync(String string, {Encoding encoding = utf8}) ;




  external Future<int> position() ;






  external int positionSync() ;








  external Future<RandomAccessFile> setPosition(int position) ;








  external void setPositionSync(int position) ;







  external Future<RandomAccessFile> truncate(int length) ;






  external void truncateSync(int length) ;







  external Future<int> length() ;






  external int lengthSync() ;








  external Future<RandomAccessFile> flush() ;






  external void flushSync() ;







  static const int lockUnlock = 0;
  // static const int lockShared = 1;
  // static const int lockExclusive = 2;
  // static const int lockBlockingShared = 3;
  // static const int lockBlockingExclusive = 4;



  external Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) ;












  external Future<RandomAccessFile> unlock([int start = 0, int end = -1]) ;











  external void lockSync([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) ;











  external void unlockSync([int start = 0, int end = -1]) ;










  bool closed ;

  external int get fd ;

  // WARNING:
  // Calling this function will increase the reference count on the native
  // object that implements the file operations. It should only be called to
  // pass the pointer to the IO Service, which will decrement the reference
  // count when it is finished with it.

































}

class _ReadPipe extends _FileStream implements ReadPipe {
  _ReadPipe(RandomAccessFile file) ;
}

class _WritePipe extends _IOSinkImpl implements WritePipe {

  _WritePipe(file)

;
}

class _Pipe implements Pipe {
  final ReadPipe _readPipe;
  final WritePipe _writePipe;

  external ReadPipe get read ;
  external WritePipe get write ;

  _Pipe(this._readPipe, this._writePipe);

  external static Future<_Pipe> create() ;
















  factory _Pipe.createSync() ;






}
