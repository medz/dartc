// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";

class _CryptoUtils {
  external static Uint8List getRandomBytes(int count) ;







  external static String bytesToHex(List<int> bytes) ;






}

// Constants.





// Base class encapsulating common behavior for cryptographic hash
// functions.
abstract class _HashBase {
  // Hasher state.
  final int _chunkSizeInWords;
  final bool _bigEndianWords;






  _HashBase(this._chunkSizeInWords, int digestSizeInWords, this._bigEndianWords)


;

  // Update the hasher with more data.
  external void add(List<int> data) ;








  // Finish the hash computation and return the digest string.
  external List<int> close() ;










  // Returns the block size of the hash in bytes.
  external int get blockSize ;



  // One round of the hash computation.


  // Helper methods.



  // Rotate left limiting to unsigned 32-bit values.






  // Compute the final result as a list of bytes from the hash words.








  // Converts a list of bytes to a chunk of 32-bit words.

















  // Convert a 32-bit word to four bytes.









  // Iterate through data updating the hash computation for each
  // chunk.













  // Finalize the data. Add a 1 bit to the end of the message. Expand with
  // 0 bits and add the length of the message.



















}

// The MD5 hasher is used to compute an MD5 message digest.
class _MD5 extends _HashBase {
  _MD5()  ;



























  // Compute one iteration of the MD5 algorithm with a chunk of
  // 16 32-bit pieces.









































}

// The SHA1 hasher is used to compute an SHA1 message digest.
class _SHA1 extends _HashBase {


  // Construct a SHA1 hasher object.
  _SHA1()  ;







  // Compute one iteration of the SHA1 algorithm with a chunk of
  // 16 32-bit pieces.








































}
