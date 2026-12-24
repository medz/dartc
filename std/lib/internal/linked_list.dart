// Copyright (c) 2017, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_internal";

/// A rudimentary linked list.
class LinkedList<T extends LinkedListEntry<T>> extends Iterable<T> {
  external T get first ;


  external T get last ;


  int length ;

  external bool get isEmpty ;

  /**
   * Adds [newLast] to the end of this linked list.
   */
  external void add(T newLast) ;













  /**
   * Adds [newFirst] to the beginning of this linked list.
   */
  external void addFirst(T newFirst) ;












  /**
   * Removes the given [node] from this list.
   *
   * If the entry is not in this linked list nothing happens.
   *
   * Also see [LinkedListEntry.unlink].
   */
  external void remove(T node) ;


















  external Iterator<T> get iterator ;
}

class LinkedListEntry<T extends LinkedListEntry<T>> {




  /**
   * Unlinks the element from its linked list.
   *
   * If the entry is not in a linked list, does nothing. Otherwise, this
   * is equivalent to calling [LinkedList.remove] on the list this entry
   * is currently in.
   */
  external void unlink() ;


}

class _LinkedListIterator<T extends LinkedListEntry<T>> implements Iterator<T> {



  external T get current ;










  _LinkedListIterator(LinkedList<T> list)  ;



  external bool moveNext() ;













}
