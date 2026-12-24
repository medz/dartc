// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:io";

class _Platform {




























  @pragma("vm:shared")
  static String executable ;
  @pragma("vm:shared")
  static String resolvedExecutable ;
  @pragma("vm:shared")
  static String? packageConfig ;



  external static String localeName() ;







  // Cache the OS environment. This can be an OSError instance if
  // retrieving the environment failed.


  external static int get numberOfProcessors ;
  external static String get pathSeparator ;
  external static String get operatingSystem ;
  external static Uri get script ;


  external static String get operatingSystemVersion ;










  external static String get localHostname ;







  external static List<String> get executableArguments ;

  external static Map<String, String> get environment ;








































  external static String get version ;
}

// Environment variables are case-insensitive on Windows. In order
// to reflect that we use a case-insensitive string map on Windows.
class _CaseInsensitiveStringMap<V> extends MapBase<String, V> {


  external bool containsKey(Object? key) ;

  external bool containsValue(Object? value) ;
  external V? operator [](Object? key) ;
  external void operator []=(String key, V value) ;



  external V putIfAbsent(String key, V ifAbsent()) ;



  external void addAll(Map<String, V> other) ;



  external V? remove(Object? key) ;


  external void clear() ;



  external void forEach(void f(String key, V value)) ;



  external Iterable<String> get keys ;
  external Iterable<V> get values ;
  external int get length ;
  external bool get isEmpty ;
  external bool get isNotEmpty ;

  external Iterable<MapEntry<String, V>> get entries ;

  external Map<K2, V2> map<K2, V2>(MapEntry<K2, V2> transform(String key, V value)) ;


  external V update(String key, V update(V value), {V ifAbsent()?}) ;


  external void updateAll(V update(String key, V value)) ;



  external void removeWhere(bool test(String key, V value)) ;



  external String toString() ;
}
