// Copyright (c) 2015, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

abstract class _IOResourceInfo {
  final String type;
  final int id;
  String get name;





  external static int get timestamp ;

  _IOResourceInfo(this.type) ;

  /// Get the full set of values for a specific implementation. This is normally
  /// looked up based on an id from a referenceValueMap.
  Map<String, dynamic> get fullValueMap;

  /// The reference map, used to return a list of values, e.g., getting
  /// all open sockets. The structure of this is shared among all subclasses.
  external Map<String, dynamic> get referenceValueMap ;






  external static int getNextID() ;
}

abstract class _ReadWriteResourceInfo extends _IOResourceInfo {
  int readBytes;
  int writeBytes;
  int readCount;
  int writeCount;
  int lastReadTime;
  int lastWriteTime;

  // Not all call sites use this. In some cases, e.g., a socket, a read does
  // not always mean that we actually read some bytes (we may do a read to see
  // if there are some bytes available).
  external void addRead(int bytes) ;





  // In cases where we read but did not necessarily get any bytes, use this to
  // update the readCount and timestamp. Manually update totalRead if any bytes
  // where actually read.
  external void didRead() ;



  external void addWrite(int bytes) ;





  _ReadWriteResourceInfo(String type)






;

  external Map<String, dynamic> get fullValueMap ;










}

class _FileResourceInfo extends _ReadWriteResourceInfo {


  final RandomAccessFile file;

  static Map<int, _FileResourceInfo> openFiles ;

  _FileResourceInfo(this.file)  ;



  external static fileOpened(_FileResourceInfo info) ;




  external static fileClosed(_FileResourceInfo info) ;




  external static Iterable<Map<String, dynamic>> getOpenFilesList() ;



  external static Future<ServiceExtensionResponse> getOpenFiles(
    String function,
    Map<String, String> params,
  ) ;






  external Map<String, dynamic> get fileInfoMap ;

  external static Future<ServiceExtensionResponse> getOpenFileInfoMapByID(
    String function,
    Map<String, String> params,
  ) ;






  external String get name ;
}

abstract class _Process implements Process {



}

class _SpawnedProcessResourceInfo extends _IOResourceInfo {

  final _Process process;
  final int startedAt;

  static Map<int, _SpawnedProcessResourceInfo> startedProcesses
;

  _SpawnedProcessResourceInfo(this.process)

 ;



  external String get name ;

  external void stopped() ;

  external Map<String, dynamic> get fullValueMap ;











  external static processStarted(_SpawnedProcessResourceInfo info) ;




  external static processStopped(_SpawnedProcessResourceInfo info) ;




  external static Iterable<Map<String, dynamic>> getStartedProcessesList() ;


  external static Future<ServiceExtensionResponse> getStartedProcesses(
    String function,
    Map<String, String> params,
  ) ;









  external static Future<ServiceExtensionResponse> getProcessInfoMapById(
    String function,
    Map<String, String> params,
  ) ;







}
