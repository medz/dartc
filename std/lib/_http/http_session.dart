// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";



// A _HttpSession is a node in a double-linked list, with _next and _prev being
// the previous and next pointers.
class _HttpSession implements HttpSession {
  // Destroyed marked. Used by the http connection to see if a session is valid.




  final _HttpSessionManager _sessionManager;
  // Pointers in timeout queue.


  final String id;



  _HttpSession(this._sessionManager, this.id) ;

  external void destroy() ;






  // Mark the session as seen. This will reset the timeout and move the node to
  // the end of the timeout queue.





  external DateTime get lastSeen ;

  external bool get isNew ;

  external void set onTimeout(void Function()? callback) ;



  // Map implementation:
  external bool containsValue(value) ;
  external bool containsKey(key) ;
  external operator [](key) ;
  external void operator []=(key, value) ;



  external putIfAbsent(key, ifAbsent) ;
  external addAll(Map other) ;
  external remove(key) ;
  external void clear() ;



  external void forEach(void f(key, value)) ;



  external Iterable<MapEntry> get entries ;

  external void addEntries(Iterable<MapEntry> entries) ;



  external Map<K, V> map<K, V>(MapEntry<K, V> transform(key, value)) ;


  external void removeWhere(bool test(key, value)) ;



  external Map<K, V> cast<K, V>() ;
  external update(key, update(value), {Function()? ifAbsent}) ;


  external void updateAll(update(key, value)) ;



  external Iterable get keys ;
  external Iterable get values ;
  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;

  external String toString() ;
}

// Private class used to manage all the active sessions. The sessions are stored
// in two ways:
//
//  * In a map, mapping from ID to HttpSession.
//  * In a linked list, used as a timeout queue.
class _HttpSessionManager {

   // 20 mins.




  _HttpSessionManager() ;

  external String createSessionId() ;





  external _HttpSession? getSession(String id) ;

  external _HttpSession createSession() ;











  external void set sessionTimeout(int timeout) ;





  external void close() ;


































































}
