/// Tests that expect an error on another line than dartc tells it, with the
/// lines on which it does. The specification says what is an error, not where
/// a compiler tells it.
/// [Errors and warnings](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1260-L1264)
const co19Places = {
  // A constant that fails inside a constructor is told there, and not only where the
  // program makes the object.
  'Language/Expressions/Instance_Creation/Const/exception_t01.dart': {13},
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A01_t03.dart': {
    22,
    27,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A02_t02.dart': {
    16,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A04_t21.dart': {
    17,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A04_t24.dart': {
    19,
    24,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A04_t25.dart': {
    32,
    45,
    49,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A04_t27.dart': {
    16,
  },
  'LanguageFeatures/Constant-update-2018/ShortCircuitOperators_A04_t30.dart': {
    34,
    47,
  },
  // What is missing is told where something else stands in its place, an opening
  // brace without an end at the brace, a second import at that one and an entry
  // that does not fit its collection at the entry.
  'Language/Expressions/Maps/syntax_t08.dart': {20},
  'Language/Libraries_and_Scripts/Imports/same_name_prefix_A01_t02.dart': {18},
  'Language/Statements/Break/syntax_t01.dart': {22},
  'Language/Statements/Continue/syntax_t01.dart': {22},
  'Language/Statements/Do/syntax_t02.dart': {21},
  'Language/Statements/Switch/syntax_t08.dart': {20},
  'Language/Statements/Try/syntax_t04.dart': {30},
  'Language/Statements/Try/syntax_t06.dart': {37},
  'Language/Statements/While/syntax_t03.dart': {20},
  'LanguageFeatures/Control-flow-collections/Null-aware-elements/disambiguating_A01_t02.dart':
      {37, 44, 51, 58, 67},
  'LanguageFeatures/Control-flow-collections/Null-aware-elements/disambiguating_A02_t02.dart':
      {36, 43, 50, 57, 64, 71, 80, 87, 94},
  // The constructor of a mixin class is told at its name in the header.
  'LanguageFeatures/Primary-constructors/static_processing_A25_t04.dart': {
    15,
    22,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A33_t03.dart': {
    14,
    21,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A33_t04.dart': {13},
  // An enum value, or a constant that the program makes, with a constructor that is
  // wrong, has no value either.
  'Language/Classes/Constructors/Constant_Constructors/initializer_not_a_constant_t01.dart':
      {28},
  'Language/Classes/Constructors/Constant_Constructors/initializer_not_a_constant_t02.dart':
      {30},
  'Language/Classes/Constructors/Constant_Constructors/initializer_not_a_constant_t03.dart':
      {27},
  'Language/Classes/Constructors/Constant_Constructors/not_a_constant_in_superclass_t01.dart':
      {33},
  'Language/Classes/Constructors/Constant_Constructors/not_a_constant_in_superclass_t02.dart':
      {37},
  'Language/Classes/Constructors/Constant_Constructors/not_a_constant_in_superclass_t03.dart':
      {34},
  'Language/Classes/Constructors/Generative_Constructors/execution_t09.dart': {
    46,
  },
  'Language/Classes/Constructors/Generative_Constructors/formal_parameter_t03.dart':
      {25},
  'Language/Classes/Constructors/Generative_Constructors/formal_parameter_t04.dart':
      {25},
  'Language/Classes/Instance_Methods/Operators/arity_1_t15.dart': {21},
  'Language/Classes/Instance_Methods/Operators/arity_1_t16.dart': {21},
  'Language/Classes/Instance_Methods/Operators/arity_2_t02.dart': {20},
  'Language/Expressions/Constants/depending_on_itself_t03.dart': {23},
  'Language/Expressions/Constants/no_other_constant_expressions_t02.dart': {26},
  'Language/Variables/Implicitly_Induced_Getters_and_Setters/final_A01_t04.dart':
      {18, 26},
  'LanguageFeatures/Enhanced-Enum/semantics_A01_t06.dart': {41},
  'LanguageFeatures/Extension-types/static_analysis_extension_types_A21_t05.dart':
      {37},
  'LanguageFeatures/Extension-types/static_analysis_extension_types_A23_t01.dart':
      {14},
  'LanguageFeatures/Primary-constructors/introduction_A02_t01.dart': {
    49,
    56,
    63,
    70,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A14_t03.dart': {34},
  'LanguageFeatures/Primary-constructors/static_processing_A23_t01.dart': {
    63,
    70,
    77,
    84,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A23_t04.dart': {
    62,
    69,
    76,
    83,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A24_t07.dart': {30},
  'LanguageFeatures/Primary-constructors/static_processing_A24_t09.dart': {31},
  'LanguageFeatures/Primary-constructors/static_processing_A28_t01.dart': {36},
  'LanguageFeatures/Primary-constructors/static_processing_A29_t01.dart': {
    26,
    35,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A34_t06.dart': {
    25,
    35,
    45,
    55,
    65,
    75,
    85,
    95,
  },
  'LanguageFeatures/Primary-constructors/static_processing_A34_t08.dart': {
    25,
    34,
    43,
    52,
    61,
    70,
    79,
    88,
  },
  'LanguageFeatures/Private-named-parameters/static_semantics_A02_t01.dart': {
    44,
  },
  'LanguageFeatures/Private-named-parameters/static_semantics_A02_t02.dart': {
    32,
    39,
  },
  'LanguageFeatures/Private-named-parameters/static_semantics_A04_t03.dart': {
    43,
  },
  'TypeSystem/inference/getter_setter_override_inference_A02_t09.dart': {
    63,
    73,
  },
};
