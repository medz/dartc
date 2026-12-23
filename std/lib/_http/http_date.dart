// Copyright (c) 2012, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";

/// Utility functions for working with dates with HTTP specific date
/// formats.
class HttpDate {
  // From RFC-2616 section "3.3.1 Full Date",
  // http://tools.ietf.org/html/rfc2616#section-3.3.1
  //
  // HTTP-date    = rfc1123-date | rfc850-date | asctime-date
  // rfc1123-date = wkday "," SP date1 SP time SP "GMT"
  // rfc850-date  = weekday "," SP date2 SP time SP "GMT"
  // asctime-date = wkday SP date3 SP time SP 4DIGIT
  // date1        = 2DIGIT SP month SP 4DIGIT
  //                ; day month year (e.g., 02 Jun 1982)
  // date2        = 2DIGIT "-" month "-" 2DIGIT
  //                ; day-month-year (e.g., 02-Jun-82)
  // date3        = month SP ( 2DIGIT | ( SP 1DIGIT ))
  //                ; month day (e.g., Jun  2)
  // time         = 2DIGIT ":" 2DIGIT ":" 2DIGIT
  //                ; 00:00:00 - 23:59:59
  // wkday        = "Mon" | "Tue" | "Wed"
  //              | "Thu" | "Fri" | "Sat" | "Sun"
  // weekday      = "Monday" | "Tuesday" | "Wednesday"
  //              | "Thursday" | "Friday" | "Saturday" | "Sunday"
  // month        = "Jan" | "Feb" | "Mar" | "Apr"
  //              | "May" | "Jun" | "Jul" | "Aug"
  //              | "Sep" | "Oct" | "Nov" | "Dec"

  /// Format a date according to
  /// [RFC-1123](http://tools.ietf.org/html/rfc1123 "RFC-1123"),
  /// e.g. `Thu, 1 Jan 1970 00:00:00 GMT`.
  external static String format(DateTime date) ;





























































  /// Parse a date string in either of the formats
  /// [RFC-1123](http://tools.ietf.org/html/rfc1123 "RFC-1123"),
  /// [RFC-850](http://tools.ietf.org/html/rfc850 "RFC-850") or
  /// ANSI C's asctime() format. These formats are listed here.
  ///
  /// * Thu, 1 Jan 1970 00:00:00 GMT
  /// * Thursday, 1-Jan-1970 00:00:00 GMT
  /// * Thu Jan  1 00:00:00 1970
  ///
  /// For more information see [RFC-2616 section
  /// 3.1.1](http://tools.ietf.org/html/rfc2616#section-3.3.1
  /// "RFC-2616 section 3.1.1").
  external static DateTime parse(String date) ;














  // Cheaper throw for [_tryParse]


















































































































































































































































































































































































































































































































































}

// Helper to make the integers of the month parsing table more readable.
extension type _MonthTableEntry._(int _) implements int {
  // TODO: Could be stored in 16 bits string if we pre-check that the characters
  // are letters (5 bits per letter, 4 bits month, 1 bit "has more").
  // Check if worth it.

  // TODO: Could store "has more" in bit 7, making `& 0x80` an 8-bit literal,
  // but then requires `& 0x7F7F` for the letters.

  // Information stored in bits:
  //   0..6: last ASCII char
  //   7: 0
  //   8..14: second ASCII char
  //   15: more with same first start letter?
  //   16-19: month number
  const _MonthTableEntry(
    int month,
    int firstLetter,
    int secondLetter,
    int thirdLetter, {
    bool hasMore = false,
  }) : _ =
           (month << 16) |
           (secondLetter << 8) |
           thirdLetter |
           (hasMore ? 0x8000 : 0);

  // TODO: Check that compilers inline these operations.

  /// Whether table has more (following) entries for the same first letter.
  external bool get hasMore ;

  /// The two ASCII characters ending this three-letter month name.
  external int get chars ;

  /// The month for this entry.
  external int get month ;
}
