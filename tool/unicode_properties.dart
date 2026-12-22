/// Writes what dart:core knows about the characters of Unicode.
///
/// Usage: dart run tool/unicode_properties.dart
///
/// The tables come from Node.js, whose strings and regular expressions follow
/// the latest version of Unicode, as ECMAScript requires.
library;

import 'dart:convert';
import 'dart:io';

const _target = 'pub/dartc_libraries/lib/core';

/// The general categories, by their short and long names. Those that are made
/// of others tell these.
const _categories = '''
Lu,Uppercase_Letter Ll,Lowercase_Letter Lt,Titlecase_Letter
Lm,Modifier_Letter Lo,Other_Letter Mn,Nonspacing_Mark Mc,Spacing_Mark
Me,Enclosing_Mark Nd,Decimal_Number,digit Nl,Letter_Number No,Other_Number
Pc,Connector_Punctuation Pd,Dash_Punctuation Ps,Open_Punctuation
Pe,Close_Punctuation Pi,Initial_Punctuation Pf,Final_Punctuation
Po,Other_Punctuation Sm,Math_Symbol Sc,Currency_Symbol Sk,Modifier_Symbol
So,Other_Symbol Zs,Space_Separator Zl,Line_Separator Zp,Paragraph_Separator
Cc,Control,cntrl Cf,Format Cs,Surrogate Co,Private_Use Cn,Unassigned
LC,Cased_Letter=Lu+Ll+Lt L,Letter=Lu+Ll+Lt+Lm+Lo
M,Mark,Combining_Mark=Mn+Mc+Me N,Number=Nd+Nl+No
P,Punctuation,punct=Pc+Pd+Ps+Pe+Pi+Pf+Po S,Symbol=Sm+Sc+Sk+So
Z,Separator=Zs+Zl+Zp C,Other=Cc+Cf+Cs+Co+Cn''';

const _properties = '''
ASCII_Hex_Digit,AHex Alphabetic,Alpha Any Assigned ASCII Bidi_Control,Bidi_C
Bidi_Mirrored,Bidi_M Case_Ignorable,CI Cased Changes_When_Casefolded,CWCF
Changes_When_Casemapped,CWCM Changes_When_Lowercased,CWL
Changes_When_Titlecased,CWT Changes_When_Uppercased,CWU Dash
Default_Ignorable_Code_Point,DI Deprecated,Dep Diacritic,Dia Emoji
Emoji_Component,EComp Emoji_Modifier,EMod Emoji_Modifier_Base,EBase
Emoji_Presentation,EPres Extended_Pictographic,ExtPict Extender,Ext
Grapheme_Base,Gr_Base Grapheme_Extend,Gr_Ext Hex_Digit,Hex
IDS_Binary_Operator,IDSB IDS_Trinary_Operator,IDST ID_Continue,IDC
ID_Start,IDS Ideographic,Ideo Join_Control,Join_C
Logical_Order_Exception,LOE Lowercase,Lower Math
Noncharacter_Code_Point,NChar Pattern_Syntax,Pat_Syn
Pattern_White_Space,Pat_WS Quotation_Mark,QMark Radical
Regional_Indicator,RI Sentence_Terminal,STerm Soft_Dotted,SD
Terminal_Punctuation,Term Unified_Ideograph,UIdeo Uppercase,Upper
Variation_Selector,VS White_Space,space XID_Continue,XIDC XID_Start,XIDS''';

const _scripts = '''
Adlm,Adlam Aghb,Caucasian_Albanian Ahom Arab,Arabic Armi,Imperial_Aramaic
Armn,Armenian Avst,Avestan Bali,Balinese Bamu,Bamum Bass,Bassa_Vah Batk,Batak
Beng,Bengali Berf,Beria_Erfe Bhks,Bhaiksuki Bopo,Bopomofo Brah,Brahmi
Brai,Braille Bugi,Buginese Buhd,Buhid Cakm,Chakma Cans,Canadian_Aboriginal
Cari,Carian Cham Cher,Cherokee Chrs,Chorasmian Copt,Coptic,Qaac
Cpmn,Cypro_Minoan Cprt,Cypriot Cyrl,Cyrillic Deva,Devanagari Diak,Dives_Akuru
Dogr,Dogra Dsrt,Deseret Dupl,Duployan Egyp,Egyptian_Hieroglyphs Elba,Elbasan
Elym,Elymaic Ethi,Ethiopic Gara,Garay Geor,Georgian Glag,Glagolitic
Gong,Gunjala_Gondi Gonm,Masaram_Gondi Goth,Gothic Gran,Grantha Grek,Greek
Gujr,Gujarati Gukh,Gurung_Khema Guru,Gurmukhi Hang,Hangul Hani,Han
Hano,Hanunoo Hatr,Hatran Hebr,Hebrew Hira,Hiragana
Hluw,Anatolian_Hieroglyphs Hmng,Pahawh_Hmong Hmnp,Nyiakeng_Puachue_Hmong
Hung,Old_Hungarian Ital,Old_Italic Java,Javanese Kali,Kayah_Li Kana,Katakana
Kawi Khar,Kharoshthi Khmr,Khmer Khoj,Khojki Kits,Khitan_Small_Script
Knda,Kannada Krai,Kirat_Rai Kthi,Kaithi Lana,Tai_Tham Laoo,Lao Latn,Latin
Lepc,Lepcha Limb,Limbu Lina,Linear_A Linb,Linear_B Lisu Lyci,Lycian
Lydi,Lydian Mahj,Mahajani Maka,Makasar Mand,Mandaic Mani,Manichaean
Marc,Marchen Medf,Medefaidrin Mend,Mende_Kikakui Merc,Meroitic_Cursive
Mero,Meroitic_Hieroglyphs Mlym,Malayalam Modi Mong,Mongolian Mroo,Mro
Mtei,Meetei_Mayek Mult,Multani Mymr,Myanmar Nagm,Nag_Mundari Nand,Nandinagari
Narb,Old_North_Arabian Nbat,Nabataean Newa Nkoo,Nko Nshu,Nushu Ogam,Ogham
Olck,Ol_Chiki Onao,Ol_Onal Orkh,Old_Turkic Orya,Oriya Osge,Osage Osma,Osmanya
Ougr,Old_Uyghur Palm,Palmyrene Pauc,Pau_Cin_Hau Perm,Old_Permic Phag,Phags_Pa
Phli,Inscriptional_Pahlavi Phlp,Psalter_Pahlavi Phnx,Phoenician Plrd,Miao
Prti,Inscriptional_Parthian Rjng,Rejang Rohg,Hanifi_Rohingya Runr,Runic
Samr,Samaritan Sarb,Old_South_Arabian Saur,Saurashtra Sgnw,SignWriting
Shaw,Shavian Shrd,Sharada Sidd,Siddham Sidt,Sidetic Sind,Khudawadi
Sinh,Sinhala Sogd,Sogdian Sogo,Old_Sogdian Sora,Sora_Sompeng Soyo,Soyombo
Sund,Sundanese Sunu,Sunuwar Sylo,Syloti_Nagri Syrc,Syriac Tagb,Tagbanwa
Takr,Takri Tale,Tai_Le Talu,New_Tai_Lue Taml,Tamil Tang,Tangut Tavt,Tai_Viet
Tayo,Tai_Yo Telu,Telugu Tfng,Tifinagh Tglg,Tagalog Thaa,Thaana Thai
Tibt,Tibetan Tirh,Tirhuta Tnsa,Tangsa Todr,Todhri Tols,Tolong_Siki Toto
Tutg,Tulu_Tigalari Ugar,Ugaritic Vaii,Vai Vith,Vithkuqi Wara,Warang_Citi
Wcho,Wancho Xpeo,Old_Persian Xsux,Cuneiform Yezi,Yezidi Yiii,Yi
Zanb,Zanabazar_Square Zinh,Inherited,Qaai Zyyy,Common Zzzz,Unknown''';

/// Reads the properties to describe, and answers with the ranges of each and
/// three mappings, as pairs of a character and what it maps to.
///
/// A character has a simple mapping if its full mapping is one character. If it
/// is more, the simple mapping is the title case letter that a few Greek
/// letters have, or for U+0130 the first of them.
///
/// Two characters are the same without their case if a pattern for one matches
/// the other. One of them stands for all: the lower case of their upper case,
/// or the first where that is more than one character.
const _script = r'''
const names = JSON.parse(require("fs").readFileSync(0, "utf8"));
const all = [];
for (let i = 0; i < 0x110000; i++) all.push(String.fromCodePoint(i));
const code = s => s.codePointAt(0), single = s => [...s].length == 1;
const ranges = {};
for (const name of names) {
  const pattern = new RegExp(`^\\p{${name}}$`, "u"), found = [];
  let last = false;
  for (let i = 0; i <= 0x110000; i++) {
    const now = i < 0x110000 && pattern.test(all[i]);
    if (now != last) found.push(i);
    last = now;
  }
  ranges[name] = found;
}
const upper = [], lower = [], fold = [], titles = new Map(), alike = {};
for (const c of all) (alike[c.toUpperCase()] ??= []).push(c);
for (const c of all) if (/^\p{Lt}$/u.test(c)) titles.set(c.toLowerCase(), c);
for (const c of all) {
  const u = c.toUpperCase(), l = c.toLowerCase();
  const up = single(u) ? u : titles.get(c) ?? c;
  const low = single(l) ? l : "i";
  if (up != c) upper.push([code(c), code(up)]);
  if (low != c) lower.push([code(c), code(low)]);
  if (!/^[\p{CWCM}\p{CWCF}\p{Lt}]$/u.test(c)) continue;
  const same = new RegExp(`^${c}$`, "iu"), back = u.toLowerCase();
  const to = single(back) && same.test(back) ? back
    : alike[u].find(d => same.test(d));
  if (to != low) fold.push([code(c), code(to)]);
}
console.log(JSON.stringify({ranges, upper, lower, fold}));
''';

Future<Map<String, Object?>> _describe(List<String> names) async {
  final node = await Process.start('node', [
    '--max-old-space-size=8000',
    '-e',
    _script,
  ]);
  node.stdin.write(jsonEncode(names));
  await node.stdin.close();
  final output = await node.stdout.transform(utf8.decoder).join();
  if (await node.exitCode != 0) {
    throw ProcessException('node', const [], 'Cannot describe Unicode');
  }
  return jsonDecode(output) as Map<String, Object?>;
}

/// [values], which grow, as the digits of their differences to base 43, the
/// lowest first. Those of one number but the last are 43 higher.
String _encode(List<int> values) {
  final codes = <int>[];
  var last = 0;
  for (final value in values) {
    var rest = value - last;
    last = value;
    while (rest >= 43) {
      codes.add(40 + 43 + rest % 43);
      rest ~/= 43;
    }
    codes.add(40 + rest);
  }
  return String.fromCharCodes(codes);
}

List<String> _words(String text) => text.split(RegExp(r'\s+'));

/// A String constant of [words] with a space between them.
String _constant(String name, List<String> words) {
  final lines = StringBuffer('const $name =');
  var line = '';
  void end() => lines.write("\n    r'$line'");
  for (final (index, word) in words.indexed) {
    var rest = index == 0 ? word : ' $word';
    while (line.length + rest.length > 70) {
      final fits = 70 - line.length;
      line += rest.substring(0, fits);
      rest = rest.substring(fits);
      end();
      line = '';
    }
    line += rest;
  }
  end();
  return '$lines;\n';
}

/// Packs [pairs] into ranges with one distance, whose characters follow each
/// other or leave out every second one: the first character from bit 40 on, how
/// many there are from bit 23, a bit for a step of two at 22, and below it the
/// distance as a signed number.
String _mapping(String name, Object? pairs) {
  final all = [
    for (final pair in pairs as List<Object?>)
      (pair as List<Object?>).cast<int>(),
  ];
  final lines = StringBuffer('const $name = <int>[\n');
  for (var i = 0; i < all.length;) {
    final [first, target] = all[i];
    bool continues(int at, int step) =>
        at < all.length &&
        all[at][0] - all[at - 1][0] == step &&
        all[at][1] - all[at][0] == target - first;
    final step = continues(i + 1, 2) ? 2 : 1;
    var count = 1;
    while (continues(i + count, step)) {
      count++;
    }
    final distance = (target - first).toUnsigned(22);
    final packed = first << 40 | count << 23 | (step - 1) << 22 | distance;
    lines.writeln('  0x${packed.toRadixString(16)},');
    i += count;
  }
  return '$lines];\n';
}

Future<void> main() async {
  final categories = [
    for (final word in _words(_categories))
      if (!word.contains('=')) word,
  ];
  final properties = _words(_properties), scripts = _words(_scripts);
  String main(String word) => word.split(',').first;
  final found = await _describe([
    for (final word in categories.followedBy(properties)) main(word),
    for (final word in scripts) ...['sc=${main(word)}', 'scx=${main(word)}'],
  ]);
  final ranges = found['ranges'] as Map<String, Object?>;
  String set(String name) =>
      _encode((ranges[name] as List<Object?>).cast<int>());

  void write(String name, String about, List<String> parts) =>
      File('$_target/$name.dart').writeAsStringSync(
        [
          "part of 'core.dart';\n",
          '// Made by tool/unicode_properties.dart.\n',
          about,
          ...parts,
        ].join('\n'),
      );
  write(
    'unicode_case',
    '''
/// Letters that a mapping changes, in ranges with one distance: the first of
/// them from bit 40 on, how many there are from bit 23, whether it leaves out
/// every second letter at bit 22, and below it the distance as a signed number.
'''
        .trimRight(),
    [
      _mapping('_upperRanges', found['upper']),
      _mapping('_lowerRanges', found['lower']),
      '/// Letters that are the same without their case as one that is not their\n/// lower case. That one stands for all of them.',
      _mapping('_foldRanges', found['fold']),
    ],
  );
  const encoding = '''
// The words of the names and of the sets are in the same order. A set has the
// first characters of ranges and those after their ends, as the digits of the
// differences between them to base 43, the lowest first. The digits of one
// number but the last are 43 higher.
''';
  write('unicode_sets', encoding, [
    _constant('_categoryNames', [
      ...categories,
      for (final word in _words(_categories))
        if (word.contains('=')) word,
    ]),
    _constant('_categorySets', [
      for (final word in categories) set(main(word)),
    ]),
    _constant('_propertyNames', properties),
    _constant('_propertySets', [
      for (final word in properties) set(main(word)),
    ]),
  ]);
  write('unicode_scripts', encoding, [
    _constant('_scriptNames', scripts),
    _constant('_scriptSets', [
      for (final word in scripts) set('sc=${main(word)}'),
    ]),
    '/// The sets of characters used in a script, or `-` if they are its own.',
    _constant('_scriptExtensionSets', [
      for (final word in scripts)
        if ((set('sc=${main(word)}'), set('scx=${main(word)}')) case (
          final own,
          final used,
        ))
          used == own ? '-' : used,
    ]),
  ]);
}
