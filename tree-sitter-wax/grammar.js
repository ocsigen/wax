/**
 * @file Tree-sitter grammar for the Wax language (a Rust-like syntax for WebAssembly).
 * @license MIT
 *
 * Re-encodes the surface syntax of `src/lib-wax/parser.mly` and `src/lib-wax/lexer.ml`.
 * It parses structure only: no type-checking, and no post-parse `#[if]`/`#[else]`
 * pairing (those are kept as sibling nodes). See tree-sitter-wax/README.md.
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

// Higher binds tighter (tree-sitter convention). Mirrors the %left/%right/
// %nonassoc declarations of parser.mly.
const PREC = {
  block: 1, // prec_ident / prec_block   (lowest tiebreak)
  branch: 2, // prec_branch  (right)   -- br_if/br_on_* payloads
  assign: 3, // = :=         (right)
  ternary: 4, // ? :          (right)
  logical_or: 5, // ||
  logical_and: 6, // &&
  compare: 7, // == != < <s ... (nonassoc)
  or: 8, // |
  xor: 9, // ^
  and: 10, // &
  shift: 11, // << >>s >>u
  add: 12, // + -
  mul: 13, // * / /s /u %s %u
  cast: 14, // as is
  unary: 15, // prefix ! + - ~
  postfix: 17, // . ( [   and postfix `!` (NonNull)
};

// Word-keywords (the keyword arms of lexer.ml's `token_rec`). Reserved via
// `word: $ => $.identifier`. Also accepted as label names (parser.mly's
// `ident_or_keyword`), so listed for `label`.
const KEYWORDS = [
  'null', 'inf', 'nan', 'tag', 'fn', 'mut', 'type', 'rec', 'open', 'nop',
  'unreachable', 'do', 'while', 'loop', 'if', 'else', 'let', 'const', 'as',
  'is', 'become', 'br', 'br_if', 'br_table', 'dispatch', 'match', 'fallthrough',
  'br_on_null',
  'br_on_non_null', 'br_on_cast', 'br_on_cast_fail', 'return', 'try',
  'try_legacy', 'catch',
  'throw', 'throw_ref', 'cont', 'suspend', 'on', 'memory', 'import', 'pagesize',
  'shared', 'descriptor', 'describes', 'data', 'table', 'elem',
];

module.exports = grammar({
  name: 'wax',

  word: $ => $.identifier,

  externals: $ => [$.block_comment],

  extras: $ => [/[ \t\r\n]/, $.line_comment, $.block_comment],

  supertypes: $ => [
    $._expression,
    $._statement,
    $._block_instruction,
    $._value_type,
  ],

  conflicts: $ => [
    // A block-instruction as a terminal block item vs the start of an
    // expression-statement that continues with a postfix/binary operator.
    [$._expression, $._block_item],
  ],

  rules: {
    source_file: $ => repeat($._module_item),

    _module_item: $ => choice(
      $._module_field,
      ';',
    ),

    // ---------------------------------------------------------------------
    // Lexical layer
    // ---------------------------------------------------------------------

    // (XID_Start | _) XID_Continue*  with apostrophe allowed in continue
    // position (lexer.ml's `ident`). A lone `_` is UNDERSCORE, handled elsewhere.
    identifier: $ =>
      /[\p{XID_Start}][\p{XID_Continue}']*|_[\p{XID_Continue}']+/u,

    // Decimal or 0x-hex, with `_` digit separators (lexer.ml's `int`). No sign.
    // The hex prefix is lowercase `0x` only, as in the lexer (`0X10` is not a
    // literal); the exponent markers below do accept either case.
    integer_literal: $ => token(choice(
      /[0-9](_?[0-9])*/,
      /0x[0-9a-fA-F](_?[0-9a-fA-F])*/,
    )),

    // decfloat | hexfloat | nan:0x… (lexer.ml's `float`).
    float_literal: $ => {
      const dec = /[0-9](_?[0-9])*/;
      const hex = /[0-9a-fA-F](_?[0-9a-fA-F])*/;
      const decExp = /[eE][+-]?[0-9](_?[0-9])*/;
      const hexExp = /[pP][+-]?[0-9](_?[0-9])*/;
      return token(choice(
        // num ('.' num?)? exp   |   num '.' num?
        seq(dec, choice(
          seq(optional(seq('.', optional(dec))), decExp),
          seq('.', optional(dec)),
        )),
        // 0x hexnum ('.' hexnum?)? pexp   |   0x hexnum '.' hexnum?
        seq(/0x/, hex, choice(
          seq(optional(seq('.', optional(hex))), hexExp),
          seq('.', optional(hex)),
        )),
        seq(/nan:0x/, hex),
      ));
    },

    string_literal: $ => seq(
      '"',
      repeat(choice(
        token.immediate(prec(1, /[^"\\\x00-\x1f\x7f]+/)),
        $.escape_sequence,
      )),
      '"',
    ),

    // A single atomic token (like the sedlex lexer), so `'a'` competes as one
    // 3-char token against the 1-char label quote and wins by longest match —
    // while `'foo` (no closing quote) fails here and falls through to a label.
    // The unescaped character class excludes `"` (and not `'`), exactly as the
    // lexer does: `'''` is the apostrophe, `'"'` must be written `'\"'`.
    char_literal: $ => token(seq(
      "'",
      choice(
        /[^"\\\x00-\x1f\x7f]/,
        /\\[tnr'"\\]/,
        /\\x[0-9a-fA-F][0-9a-fA-F]/,
        /\\u\{[0-9a-fA-F](_?[0-9a-fA-F])*\}/,
      ),
      "'",
    )),

    escape_sequence: $ => token.immediate(choice(
      /\\[tnr'"\\]/,
      /\\x[0-9a-fA-F][0-9a-fA-F]/,
      /\\u\{[0-9a-fA-F](_?[0-9a-fA-F])*\}/,
    )),

    line_comment: $ => token(seq('//', /[^\r\n]*/)),

    // A `'` followed by an identifier or keyword (parser.mly's `label`). Kept at
    // the grammar level (not a single token) so `'a'` still lexes as a char.
    label: $ => seq("'", field('name', $._label_name)),

    _label_name: $ => choice($.identifier, ...KEYWORDS),

    // ---------------------------------------------------------------------
    // Types
    // ---------------------------------------------------------------------

    _value_type: $ => choice(
      $.reference_type,
      $.primitive_type,
    ),

    // i32/i64/f32/f64/v128 (value), i8/i16 (storage). Also the abstract heap
    // and cast names — all plain identifiers, distinguished in queries.
    primitive_type: $ => $.identifier,

    // & ?? !? heap_type   (parser.mly's `reference_type`)
    reference_type: $ => seq(
      '&',
      optional(field('nullable', '?')),
      optional(field('exact', '!')),
      field('heap', $._heap_type),
    ),

    _heap_type: $ => choice('cont', alias($.identifier, $.type_identifier)),

    _type_name: $ => alias($.identifier, $.type_identifier),

    // cast_type (parser.mly's `cast_type`): a value/cast name, a reference type, or
    // `& ?? fn functype`.
    _cast_type: $ => choice(
      $.primitive_type,
      $.reference_type,
      seq('&', optional('?'), 'fn', $.function_type),
    ),

    // ( params ) (-> results)?   (parser.mly's `function_type`)
    function_type: $ => seq(
      field('parameters', $.parameter_list),
      optional(seq('->', field('result', $._result_type))),
    ),

    parameter_list: $ => seq(
      '(',
      sepByTrailing(',', $.parameter),
      ')',
    ),

    parameter: $ => choice(
      seq(field('name', $.identifier), ':', field('type', $._value_type)),
      field('type', $._value_type),
    ),

    _result_type: $ => choice(
      seq('(', ')'),
      $._value_type,
      seq('(', sepBy1Trailing(',', $._value_type), ')'),
    ),

    // Struct/array/func/cont composite types (parser.mly's `composite_type`).
    struct_type: $ => seq(
      '{',
      choice(
        '..',
        seq('..', ',', sepByTrailing(',', $.struct_type_field)),
        sepByTrailing(',', $.struct_type_field),
      ),
      '}',
    ),

    struct_type_field: $ => seq(
      field('name', $.identifier),
      ':',
      field('type', $.field_type),
    ),

    field_type: $ => seq(
      optional('mut'),
      field('type', $._storage_type),
    ),

    _storage_type: $ => choice($.reference_type, $.primitive_type),

    array_type: $ => seq('[', $.field_type, ']'),

    _composite_type: $ => choice(
      $.struct_type,
      seq('fn', $.function_type),
      $.array_type,
      seq('cont', field('type', $._type_name)),
    ),

    // type name (: super)? = open? (describes X)? (descriptor Y)? comp ;
    type_definition: $ => seq(
      'type',
      field('name', $.identifier),
      optional(seq(':', field('supertype', $._type_name))),
      '=',
      optional('open'),
      optional(seq('describes', field('describes', $._type_name))),
      optional(seq('descriptor', field('descriptor', $._type_name))),
      field('body', $._composite_type),
      ';',
    ),

    rec_type: $ => seq('rec', '{', repeat($.type_definition), '}'),

    // type name = value_type ;   (a value-type alias, parser.mly's `type_alias`)
    type_alias: $ => seq(
      'type',
      field('name', $.identifier),
      '=',
      field('type', $._value_type),
      ';',
    ),

    // ---------------------------------------------------------------------
    // Expressions
    // ---------------------------------------------------------------------

    _expression: $ => choice(
      $._plaininstr,
      $._block_instruction,
      $.attributed_expression,
    ),

    // A hint attribute prefixing an expression takes the whole of it: the rule
    // carries the loosest precedence, so every operator extends the expression
    // under the attribute (parser.mly `expression: hint_attr expression` at
    // prec_block). Which attributes are hints, and where they may sit, is the
    // wax parser's semantic check, not the grammar's.
    attributed_expression: $ => prec.right(PREC.block, seq(
      $.attribute,
      $._expression,
    )),

    _plaininstr: $ => choice(
      $.null,
      $.hole,
      $.identifier,
      $.path_expression,
      $.parenthesized_expression,
      $.sequence_expression,
      $.call_expression,
      $.char_literal,
      $.string_literal,
      $.typed_string_expression,
      $.integer_literal,
      $.float_literal,
      $.inf,
      $.nan,
      $.struct_expression,
      $.struct_default_expression,
      $.array_expression,
      $.tee_expression,
      $.cast_expression,
      $.cast_desc_expression,
      $.test_expression,
      $.struct_get_expression,
      $.get_descriptor_expression,
      $.struct_set_expression,
      $.binary_expression,
      $.unary_expression,
      $.non_null_expression,
      $.array_get_expression,
      $.array_set_expression,
      $.select_expression,
      $.branch_expression,
      $.suspend_expression,
      $.on_expression,
    ),

    null: $ => 'null',
    hole: $ => '_',
    inf: $ => 'inf',
    nan: $ => 'nan',

    path_expression: $ => prec(PREC.postfix, seq(
      field('root', $.identifier),
      '::',
      field('member', $.identifier),
    )),

    parenthesized_expression: $ => seq('(', $._expression,
      optional(seq(':', field('type', $._value_type))), ')'),

    sequence_expression: $ => seq(
      '(',
      $._expression,
      ',',
      sepByTrailing(',', $._expression),
      ')',
    ),

    call_expression: $ => prec(PREC.postfix, seq(
      field('function', $._expression),
      field('arguments', $.argument_list),
    )),

    argument_list: $ => seq('(',
      sepByTrailing(',', choice($.labelled_argument, $._expression)), ')'),

    // A labelled immediate argument of a memory access:
    // m.store32(p, v, offset: 16, align: 1), m.load8_lane(p, v, lane: 3).
    labelled_argument: $ => seq(
      // `tag` is a keyword (tag declarations) but also the label of a
      // switch's tag immediate (parser.mly argument).
      field('label', choice($.identifier, alias('tag', $.identifier))),
      ':', field('value', $._expression)),

    typed_string_expression: $ => prec(PREC.postfix, seq(
      field('type', $.identifier),
      '#',
      field('value', $.string_literal),
    )),

    // {} | { fields } | { x | fields } | { descriptor(d) | fields }. The base is
    // a type name or a `descriptor(…)` clause, never an arbitrary expression.
    struct_expression: $ => prec(PREC.block, seq(
      '{',
      optional(choice(
        seq(field('base', $._struct_base), '|',
          sepByTrailing(',', $.field_initializer)),
        sepBy1Trailing(',', $.field_initializer),
      )),
      '}',
    )),

    // { x | .. } | { .. } | { descriptor(d) | .. }
    struct_default_expression: $ => prec(PREC.block, seq(
      '{',
      optional(seq(field('base', $._struct_base), '|')),
      '..',
      '}',
    )),

    _struct_base: $ => choice($._type_name, $.descriptor_operand),

    field_initializer: $ => choice(
      seq(field('name', $.identifier), ':', field('value', $._expression)),
      field('name', $.identifier), // punning: {x} == {x: x}
    ),

    descriptor_operand: $ => seq('descriptor', '(', $._expression, ')'),

    // [ body ] | [ t | body ]
    array_expression: $ => prec(PREC.block, seq(
      '[',
      optional(seq(field('type', $.identifier), '|')),
      optional($._array_body),
      ']',
    )),

    _array_body: $ => choice(
      sepBy1Trailing(',', $._expression),
      seq(field('element', $._expression), ';', field('length', $._expression)),
      seq('..', ';', field('length', $._expression)),
      seq(field('data', $.identifier), '@', field('offset', $._expression),
        ';', field('length', $._expression)),
    ),

    tee_expression: $ => prec.right(PREC.assign, seq(
      field('name', $.identifier),
      ':=',
      field('value', $._expression),
    )),

    cast_expression: $ => prec.left(PREC.cast, seq(
      field('value', $._expression),
      'as',
      field('type', $._cast_type),
    )),

    cast_desc_expression: $ => prec.left(PREC.cast, seq(
      field('value', $._expression),
      'as',
      optional('?'),
      field('descriptor', $.descriptor_operand),
    )),

    test_expression: $ => prec.left(PREC.cast, seq(
      field('value', $._expression),
      'is',
      field('type', $.reference_type),
    )),

    struct_get_expression: $ => prec(PREC.postfix, seq(
      field('value', $._expression),
      '.',
      field('field', $.identifier),
    )),

    get_descriptor_expression: $ => prec(PREC.postfix, seq(
      field('value', $._expression),
      '.',
      'descriptor',
    )),

    struct_set_expression: $ => prec.right(PREC.assign, seq(
      field('target', $.struct_get_expression),
      '=',
      field('value', $._expression),
    )),

    array_get_expression: $ => prec(PREC.postfix, seq(
      field('array', $._expression),
      '[',
      field('index', $._expression),
      ']',
    )),

    // `a[i] = v` is a plaininstr, not a statement form (parser.mly ArraySet), so
    // it may also appear in expression position — as a sequence element, say.
    // Built on `array_get_expression` like `struct_set_expression` is on
    // `struct_get_expression`: the target has to reduce before the `=`, since the
    // postfix precedence of the access outranks the assignment.
    array_set_expression: $ => prec.right(PREC.assign, seq(
      field('target', $.array_get_expression),
      '=',
      field('value', $._expression),
    )),

    non_null_expression: $ => prec(PREC.postfix, seq($._expression, '!')),

    select_expression: $ => prec.right(PREC.ternary, seq(
      field('condition', $._expression),
      '?',
      field('consequence', $._expression),
      ':',
      field('alternative', $._expression),
    )),

    unary_expression: $ => prec(PREC.unary, seq(
      field('operator', choice('!', '-', '+', '~')),
      field('operand', $._expression),
    )),

    binary_expression: $ => {
      const table = [
        // The compiler makes comparisons nonassoc (chaining is a type error);
        // tree-sitter has no nonassoc, so we accept chains as left-associative.
        [PREC.compare, choice('==', '!=', '<', '<s', '<u', '>', '>s', '>u',
          '<=', '<=s', '<=u', '>=', '>=s', '>=u'), 'left'],
        [PREC.logical_or, '||', 'left'],
        [PREC.logical_and, '&&', 'left'],
        [PREC.or, '|', 'left'],
        [PREC.xor, '^', 'left'],
        [PREC.and, '&', 'left'],
        [PREC.shift, choice('<<', '>>s', '>>u'), 'left'],
        [PREC.add, choice('+', '-'), 'left'],
        [PREC.mul, choice('*', '/', '/s', '/u', '%s', '%u'), 'left'],
      ];
      return choice(...table.map(([p, op, assoc]) => {
        const rule = seq(
          field('left', $._expression),
          field('operator', op),
          field('right', $._expression),
        );
        return assoc === 'left' ? prec.left(p, rule)
          : assoc === 'right' ? prec.right(p, rule)
            : prec(p, rule);
      }));
    },

    // Operand-carrying conditional branches (parser.mly's `branch_expr`).
    branch_expression: $ => prec.right(PREC.branch, seq(
      choice(
        seq('br_if', field('label', $.label), field('value', $._expression)),
        seq('br_on_null', field('label', $.label), field('value', $._expression)),
        seq('br_on_non_null', field('label', $.label), field('value', $._expression)),
        seq('br_on_cast', field('label', $.label),
          field('type', $.reference_type), field('value', $._expression)),
        seq('br_on_cast_fail', field('label', $.label),
          field('type', $.reference_type), field('value', $._expression)),
        seq('br_on_cast', field('label', $.label), optional('?'),
          field('descriptor', $.descriptor_operand), field('value', $._expression)),
        seq('br_on_cast_fail', field('label', $.label), optional('?'),
          field('descriptor', $.descriptor_operand), field('value', $._expression)),
      ),
    )),

    // Stack-switching / continuation ops. The resume family and switch are
    // method calls on the continuation reference and cont.new/cont.bind are
    // T:: paths (both parse via the generic call/path rules); only suspend
    // keeps a keyword form, plus the postfix `on` handler clause, which binds
    // like as/is (parser.mly on_clause / expression ON).
    suspend_expression: $ => seq('suspend', field('tag', $._type_name), $.argument_list),
    on_expression: $ => prec.left(PREC.cast, seq(
      $._expression, 'on', $.on_clauses)),

    on_clauses: $ => seq('[', sepByTrailing(',', $.on_clause), ']'),
    on_clause: $ => choice(
      seq(field('tag', $.identifier), '->', field('label', $.label)),
      // `switch` is a contextual identifier here (no longer a keyword).
      seq(field('tag', $.identifier), '->', 'switch'),
    ),

    // ---------------------------------------------------------------------
    // Statements & blocks
    // ---------------------------------------------------------------------

    block: $ => seq(optional($.block_label), $._braced_block),

    // The final ';' of a block is optional (a block's last statement may omit
    // it), so a bare trailing `_statement` (no ';') may follow the ';'-separated
    // items. Mirrors the wax grammar's `raw_statement_list -> statement
    // option(';' ...)` (src/lib-wax/parser.mly; ERROR-MESSAGES.md step 22). A
    // non-final non-block statement still needs its ';' (it can only be a
    // `_block_item`), so a genuinely missing internal ';' still fails to parse.
    _braced_block: $ => seq('{', repeat($._block_item), optional($._statement), '}'),

    block_label: $ => seq($.label, ':'),

    // A statement-level hint attribute is served by `attributed_expression`
    // appearing directly as a block item: a hinted block instruction keeps the
    // `;`-less form, and a hinted plain statement's `;` is absorbed by the
    // empty-statement item (parser.mly `raw_statement_list -> hint_attr
    // raw_statement_list`, which attaches the hint to the next item).
    // Statement-only forms (`let`, `=`, `return`, …) admit no attribute — the
    // wax parser rejects a hint there too.
    _block_item: $ => choice(
      ';',
      seq($._statement, ';'),
      $._block_instruction,
      $.attributed_expression,
      $._conditional_statement,
    ),

    _statement: $ => choice(
      $._plaininstr,
      $.nop,
      $.unreachable,
      $.assignment_statement,
      $.compound_assignment_statement,
      $.discard_statement,
      $.let_statement,
      $.br_statement,
      $.br_table_statement,
      $.return_statement,
      $.throw_statement,
      $.throw_ref_statement,
      $.become_statement,
      $.fallthrough_statement,
    ),

    nop: $ => 'nop',
    unreachable: $ => 'unreachable',

    assignment_statement: $ => seq(
      field('name', $.identifier),
      '=',
      field('value', $._expression),
    ),

    compound_assignment_statement: $ => seq(
      field('name', $.identifier),
      field('operator', choice(
        '+=', '-=', '*=', '/=', '/s=', '/u=', '%s=', '%u=',
        '&=', '|=', '^=', '<<=', '>>s=', '>>u=',
      )),
      field('value', $._expression),
    ),

    discard_statement: $ => seq(
      '_',
      optional(seq(':', field('type', $._value_type))),
      '=',
      field('value', $._expression),
    ),

    let_statement: $ => seq(
      'let',
      choice(
        seq(field('pattern', $._pattern),
          optional(seq(':', field('type', $._value_type))),
          optional(seq('=', field('value', $._expression)))),
        seq('(', sepByTrailing(',', $.let_binding), ')',
          optional(seq('=', field('value', $._expression)))),
      ),
    ),

    let_binding: $ => seq(
      field('pattern', $._pattern),
      optional(seq(':', field('type', $._value_type))),
    ),

    _pattern: $ => choice($.identifier, alias('_', $.wildcard)),

    br_statement: $ => prec.right(PREC.branch, seq(
      'br',
      field('label', $.label),
      optional(field('value', $._expression)),
    )),

    br_table_statement: $ => seq(
      'br_table',
      '[',
      // Positional or keyed, as for a dispatch.
      optional(choice(
        repeat1(seq($.label, ',')),
        repeat1(seq($.dispatch_key, ',')),
      )),
      'else',
      field('default', $.label),
      ']',
      field('value', $._expression),
    ),

    return_statement: $ => prec.right(PREC.branch, seq(
      'return',
      optional(field('value', $._expression)),
    )),

    throw_statement: $ => seq(
      'throw',
      field('tag', $._type_name),
      field('arguments', $.argument_list),
    ),

    throw_ref_statement: $ => seq('throw_ref', field('value', $._expression)),

    become_statement: $ => seq(
      'become',
      field('function', $._expression),
      $.argument_list,
    ),

    // Ends an arm that runs on into the next one.
    fallthrough_statement: $ => 'fallthrough',

    // Block-shaped instructions: no trailing `;` needed (parser.mly's `blockinstr`).
    _block_instruction: $ => choice(
      $.do_expression,
      $.while_expression,
      $.loop_expression,
      $.if_expression,
      $.match_expression,
      $.dispatch_expression,
      $.try_table_expression,
      $.try_expression,
      $.try_legacy_expression,
    ),

    do_expression: $ => seq(
      optional($.block_label),
      'do',
      optional(field('type', $._block_type)),
      field('body', $._braced_block),
    ),

    while_expression: $ => seq(
      optional($.block_label),
      'while',
      field('condition', $._expression),
      optional(seq(':', '(',
        field('step', choice($._statement, $.attributed_expression)), ')')),
      field('body', $._braced_block),
    ),

    loop_expression: $ => seq(
      optional($.block_label),
      'loop',
      optional(field('type', $._block_type)),
      field('body', $._braced_block),
    ),

    if_expression: $ => prec.right(seq(
      optional($.block_label),
      'if',
      field('condition', $._expression),
      optional(seq('=>', field('type', $._block_type))),
      field('consequence', $._braced_block),
      optional(seq('else', field('alternative', $._braced_block))),
    )),

    match_expression: $ => seq(
      optional($.block_label),
      'match',
      field('value', $._expression),
      optional(seq('=>', field('type', $._block_type))),
      '{',
      repeat(choice($.match_arm, ';')),
      field('default', $.match_default),
      '}',
    ),

    match_arm: $ => seq(
      field('pattern', $._match_pattern),
      '=>',
      field('body', $._braced_block),
    ),

    _match_pattern: $ => choice(
      seq(field('name', $.identifier), ':', field('type', $.reference_type)),
      field('type', $.reference_type),
      'null',
    ),

    match_default: $ => seq('_', '=>', field('body', $._braced_block)),

    dispatch_expression: $ => seq(
      optional($.block_label),
      'dispatch',
      field('index', $._expression),
      '[',
      // Positional (`'a, 'b,`) or keyed (`0 -> 'a, K -> 'b,`); they do not mix.
      optional(choice(
        repeat1(seq($.label, ',')),
        repeat1(seq($.dispatch_key, ',')),
      )),
      'else',
      field('default', $.label),
      ']',
      optional(seq('=>', field('type', $._block_type))),
      '{',
      repeat(choice($.dispatch_arm, ';')),
      '}',
    ),

    dispatch_key: $ => seq(
      field('key', choice($.integer_literal, $.identifier)),
      '->',
      field('label', $.label),
    ),

    dispatch_arm: $ => seq(
      field('label', $.label),
      ':',
      field('body', $._braced_block),
    ),

    try_table_expression: $ => seq(
      optional($.block_label),
      'try',
      optional(field('type', $._block_type)),
      field('body', $._braced_block),
      'catch',
      '[',
      sepByTrailing(',', $.catch_clause),
      ']',
    ),

    catch_clause: $ => choice(
      seq(field('tag', $.identifier), '->', field('label', $.label)),
      seq(field('tag', $.identifier), '&', '->', field('label', $.label)),
      seq('_', '->', field('label', $.label)),
      seq('_', '&', '->', field('label', $.label)),
    ),

    // The structured try (try_table with inline fall-through arms;
    // parser.mly TryCatch); the catch-all arm is last.
    try_expression: $ => seq(
      optional($.block_label),
      'try',
      optional(field('type', $._block_type)),
      field('body', $._braced_block),
      'catch',
      '{',
      repeat(choice($.trycatch_arm, ';')),
      optional(seq($.trycatch_all, repeat(';'))),
      '}',
    ),

    catch_binding: $ => choice($.identifier, '_'),

    catch_params: $ => seq(
      '(',
      optional(seq($.catch_binding, repeat(seq(',', $.catch_binding)), optional(','))),
      ')',
    ),

    trycatch_arm: $ => seq(
      field('tag', $.identifier),
      choice(
        seq(optional(field('params', $.catch_params)), '=>'),
        seq('&', optional(field('ref', $.catch_binding)), '=>'),
        seq(field('params', $.catch_params), '&', field('ref', $.catch_binding), '=>'),
      ),
      field('body', $._braced_block),
    ),

    trycatch_all: $ => seq(
      '_',
      optional(seq('&', optional(field('ref', $.catch_binding)))),
      '=>',
      field('body', $._braced_block),
    ),

    // The deprecated legacy try/catch instructions, under their own keyword.
    try_legacy_expression: $ => seq(
      optional($.block_label),
      'try_legacy',
      optional(field('type', $._block_type)),
      field('body', $._braced_block),
      'catch',
      '{',
      repeat(choice($.legacy_catch, ';')),
      optional(seq($.legacy_catch_all, repeat(';'))),
      '}',
    ),

    legacy_catch: $ => seq(
      field('tag', $.identifier),
      '=>',
      field('body', $._braced_block),
    ),

    legacy_catch_all: $ => seq('_', '=>', field('body', $._braced_block)),

    // block_type (parser.mly's `block_type`): a parenthesized param/result signature,
    // or a bare single value type.
    _block_type: $ => choice(
      seq('(', sepByTrailing(',', $._value_type), ')',
        optional(seq('->', field('result', $._result_type)))),
      $._value_type,
    ),

    // Statement-level conditional compilation (parser.mly's `cond_stmt`). Kept as
    // sibling nodes; not paired with a following `#[else]`.
    _conditional_statement: $ => choice(
      $.conditional_if_statement,
      $.conditional_else_statement,
    ),

    conditional_if_statement: $ => seq(
      '#', '[', 'if', '(', field('condition', $._condition), ')', ']',
      field('body', $._braced_block),
    ),

    conditional_else_statement: $ => seq(
      '#', '[', 'else', ']',
      field('body', $._braced_block),
    ),

    // ---------------------------------------------------------------------
    // Module fields
    // ---------------------------------------------------------------------

    _module_field: $ => choice(
      $.rec_type,
      $.type_definition,
      $.type_alias,
      $.inner_attribute,
      $._attributed_definition,
      $.import_field,
      $.import_group,
      $.conditional_if_field,
      $.conditional_else_field,
    ),

    _attributed_definition: $ => seq(repeat($.attribute), $._definition),

    _definition: $ => choice(
      $.function_definition,
      $.global_definition,
      $.memory_definition,
      $.data_definition,
      $.table_definition,
      $.element_definition,
      $.tag_definition,
    ),

    // A definition takes no exact marker (`fn f!` / `fn f: !T` is an error: a
    // definition is always exact) and, like every signature, only carries a
    // result type when it has a parameter list.
    function_definition: $ => seq(
      'fn',
      field('name', $.identifier),
      optional(seq(':', field('type', $._type_name))),
      optional($._signature),
      field('body', $.block),
    ),

    // The `( … ) -> …` tail of an `fn`/`tag` declaration. Same shape as
    // `function_type`, but with the parts fielded on the declaration itself.
    _signature: $ => seq(
      field('parameters', $.parameter_list),
      optional(seq('->', field('result', $._result_type))),
    ),

    global_definition: $ => seq(
      field('kind', choice('let', 'const')),
      field('name', $.identifier),
      optional(seq(':', field('type', $._value_type))),
      '=',
      field('value', $._expression),
      ';',
    ),

    tag_definition: $ => seq(
      'tag',
      field('name', $.identifier),
      optional(seq(':', field('type', $._type_name))),
      optional(field('signature', $.function_type)),
      ';',
    ),

    memory_definition: $ => seq(
      'memory',
      field('name', $.identifier),
      ':',
      field('address_type', $.identifier),
      optional($.limits),
      optional($.page_size),
      optional('shared'),
      choice(';', seq('{', repeat($.memory_data_item), '}')),
    ),

    memory_data_item: $ => seq(
      'data',
      field('name', $._data_name),
      '@', '[', field('offset', $._expression), ']',
      optional(seq('=', field('init', $.data_init))),
      ';',
    ),

    limits: $ => seq(
      '[',
      field('min', $.integer_literal),
      optional(seq(',', field('max', $.integer_literal))),
      ']',
    ),

    page_size: $ => seq('pagesize', $.integer_literal),

    data_definition: $ => seq(
      'data',
      field('name', $._data_name),
      optional(seq('@', field('memory', $.identifier),
        '[', field('offset', $._expression), ']')),
      optional(seq('=', field('init', $.data_init))),
      ';',
    ),

    _data_name: $ => choice(alias('_', $.wildcard), $.identifier),

    data_init: $ => sepBy1('++', $._data_element),

    _data_element: $ => choice(
      $.string_literal,
      $.data_run,
    ),

    data_run: $ => seq(
      '[',
      field('type', $.identifier),
      ':',
      sepByTrailing(',', $._data_run_item),
      ']',
    ),

    _data_run_item: $ => choice(
      $.data_number,
      $.data_vector,
    ),

    data_vector: $ => seq(
      field('shape', $.identifier),
      '(',
      sepByTrailing(',', $.data_number),
      ')',
    ),

    data_number: $ => seq(
      optional(choice('+', '-')),
      choice($.integer_literal, $.float_literal, 'inf', 'nan'),
    ),

    table_definition: $ => seq(
      'table',
      field('name', $.identifier),
      ':',
      optional(field('address_type', $.identifier)),
      field('type', $.reference_type),
      optional($.limits),
      optional(seq('=', field('init', $._expression))),
      ';',
    ),

    element_definition: $ => seq(
      'elem',
      field('name', $.identifier),
      ':',
      field('type', $.reference_type),
      optional(seq('@', field('table', $.identifier),
        '[', field('offset', $._expression), ']')),
      '=',
      '[', sepByTrailing(',', $._expression), ']',
      ';',
    ),

    // import "mod" item   |   import "mod" { item; … }
    import_field: $ => seq(
      'import',
      field('module', $.string_literal),
      field('item', $.import_item),
    ),

    import_group: $ => seq(
      'import',
      field('module', $.string_literal),
      '{',
      repeat(choice($.import_item, ';')),
      '}',
    ),

    import_item: $ => seq(
      repeat($.attribute),
      $._import_kind,
      ';',
    ),

    _import_kind: $ => choice(
      $.import_function,
      $.import_global,
      $.import_tag,
      $.import_memory,
      $.import_table,
    ),

    // An imported function may be declared exact, with the `!` on either the name
    // or the type reference (never both).
    import_function: $ => seq(
      'fn',
      field('name', $.identifier),
      choice(
        seq(field('exact', '!'), optional(seq(':', field('type', $._type_name)))),
        optional(seq(':', optional(field('exact', '!')),
          field('type', $._type_name))),
      ),
      optional($._signature),
    ),

    import_global: $ => seq(
      field('kind', choice('let', 'const')),
      field('name', $.identifier),
      ':',
      field('type', $._value_type),
    ),

    import_tag: $ => seq(
      'tag',
      field('name', $.identifier),
      optional(seq(':', field('type', $._type_name))),
      optional(field('signature', $.function_type)),
    ),

    import_memory: $ => seq(
      'memory',
      field('name', $.identifier),
      ':',
      field('address_type', $.identifier),
      optional($.limits),
      optional($.page_size),
      optional('shared'),
    ),

    import_table: $ => seq(
      'table',
      field('name', $.identifier),
      ':',
      optional(field('address_type', $.identifier)),
      field('type', $.reference_type),
      optional($.limits),
    ),

    // ---------------------------------------------------------------------
    // Attributes & conditions
    // ---------------------------------------------------------------------

    attribute: $ => seq(
      '#', '[',
      field('name', $._attribute_name),
      choice(
        optional(seq('=', field('value', $._expression))),
        // The compilation-hints call-target list `#[targets(f: 0.73, …)]`. Its
        // payload is a list, which neither other attribute shape can carry, so
        // it is its own alternative here as it is its own production in
        // parser.mly; the `(` after the name selects it. That the name must be
        // `targets` is the wax parser's semantic check, not the grammar's.
        seq('(', sepByTrailing(',', $.hint_target), ')'),
      ),
      optional(seq(',', 'if', '(', field('guard', $._condition), ')')),
      ']',
    ),

    hint_target: $ => seq(
      field('function', $.identifier),
      ':',
      field('frequency', choice($.float_literal, $.integer_literal)),
    ),

    _attribute_name: $ => choice($.identifier, 'import'),

    inner_attribute: $ => seq(
      '#', '!', '[',
      field('name', $.identifier),
      optional(seq('=', field('value', $._expression))),
      ']',
    ),

    conditional_if_field: $ => seq(
      '#', '[', 'if', '(', field('condition', $._condition), ')', ']',
      '{', repeat($._module_item), '}',
    ),

    conditional_else_field: $ => seq(
      '#', '[', 'else', ']',
      '{', repeat($._module_item), '}',
    ),

    _condition: $ => choice(
      $._condition_variable,
      $.condition_comparison,
      $.condition_combinator,
    ),

    // A condition variable: any identifier, a keyword included (as for a label;
    // parser.mly's `condition_variable`).
    _condition_variable: $ => choice(
      $.identifier,
      alias(choice(...KEYWORDS), $.identifier),
    ),

    condition_comparison: $ => seq(
      field('name', $._condition_variable),
      field('operator', choice('=', '!=', '<', '>', '<=', '>=')),
      field('value', $._condition_literal),
    ),

    condition_combinator: $ => seq(
      field('kind', choice('all', 'any', 'not')),
      '(',
      sepByTrailing(',', $._condition),
      ')',
    ),

    _condition_literal: $ => choice(
      seq('(', $.integer_literal, ',', $.integer_literal, ',', $.integer_literal, ')'),
      $.string_literal,
    ),
  },
});

/** Zero or more `rule` separated by `sep`, with optional trailing separator. */
function sepByTrailing(sep, rule) {
  return optional(sepBy1Trailing(sep, rule));
}

/** One or more `rule` separated by `sep` (no trailing separator). */
function sepBy1(sep, rule) {
  return seq(rule, repeat(seq(sep, rule)));
}

/** One or more `rule` separated by `sep`, with optional trailing separator. */
function sepBy1Trailing(sep, rule) {
  return seq(rule, repeat(seq(sep, rule)), optional(sep));
}
