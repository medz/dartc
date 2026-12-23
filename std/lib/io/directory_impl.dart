// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

class _Directory extends FileSystemEntity implements Directory {
  final String _path;


  _Directory(this._path) ;

  _Directory.fromRawPath(Uint8List rawPath)

;

  external String get path ;

























  external static Directory get current ;











  external static void set current(Object? path) ;
























  external Uri get uri ;



  external Future<bool> exists() ;









  external bool existsSync() ;







  external Directory get absolute ;

  external Future<Directory> create({bool recursive = false}) ;






















  external void createSync({bool recursive = false}) ;












  external static Directory get systemTemp ;


  external Future<Directory> createTemp([String? prefix]) ;




























  external Directory createTempSync([String? prefix]) ;















































  external Future<Directory> rename(String newPath) ;










  external Directory renameSync(String newPath) ;







  external Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) ;











  external List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) ;















  external String toString() ;
}

abstract class _AsyncDirectoryListerOps {
  external factory _AsyncDirectoryListerOps._(int pointer);


}

class _AsyncDirectoryLister {
  static const int listFile = 0;
  static const int listDirectory = 1;
  static const int listLink = 2;
  static const int listError = 3;
  static const int listDone = 4;

  static const int responseType = 0;
  static const int responsePath = 1;
  static const int responseComplete = 1;
  static const int responseError = 2;

  final Uint8List rawPath;
  final bool recursive;
  final bool followLinks;

  final controller = StreamController<FileSystemEntity>(sync: true);
  bool canceled ;
  bool nextRunning ;
  bool closed ;

  Completer closeCompleter ;

  _AsyncDirectoryLister(this.rawPath, this.recursive, this.followLinks) ;






  // WARNING:
  // Calling this function will increase the reference count on the native
  // object that implements the async directory lister operations. It should
  // only be called to pass the pointer to the IO Service, which will decrement
  // the reference count when it is finished with it.




  external Stream<FileSystemEntity> get stream ;

  external void onListen() ;



















  external void onResume() ;





  external Future onCancel() ;









  external void next() ;



















































  external void close() ;


















  external void error(List<Object?> message) ;


























}
