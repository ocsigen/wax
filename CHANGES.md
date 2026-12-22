# Changelog

This is the changelog for the `wax` / `wax-lib` opam packages. `dune-release`
reads the top entry's version and notes when cutting an opam release (see
[`RELEASING.md`](RELEASING.md)). The VS Code extension keeps its own changelog,
[`editors/vscode/CHANGELOG.md`](editors/vscode/CHANGELOG.md); the tree-sitter
grammar keeps none, and both are versioned independently of the toolchain.

## Unreleased

### Language

- `a.shuffle_i8x16` now takes the second vector before the 16 lane indices,
  grouped in a labelled `lanes:` list:
  `a.shuffle_i8x16(b, lanes: [0, 16, 1, 17, …])`, instead of
  `a.shuffle_i8x16(0, 16, …, b)`.
- A `dispatch` or `br_table` bracket can be keyed,
  `[TAG_A -> 'a, 3 -> 'b, else 'other]`: each entry names the index it maps,
  as an integer literal or a `const` `i32` global, so renumbering a constant
  can no longer silently send an index to the wrong case. Indices no key names
  go to the `else` label. Two keys with the same value, a key that is not a
  constant known at compile time (an imported global, say) and a key above
  65535 are errors. Converting a WebAssembly module writes a table keyed by
  integer literals when most of its entries go to the default.
- Arms of a structured `try ... catch` can now bind or discard their payload
  and `&exn` reference in the arm header instead of leaving them on the stack:
  `overflow(code) => { code + 1; }`, `pair(a, _) & exn => { … }`,
  `timeout & _ => { 0 - 1; }`, `_ & exn => { throw_ref exn; }`. Each binding
  lowers directly to a `local.set` (or `drop` for `_`) at the start of the arm;
  bare `tag => { _; }` and `tag & => { … }` remain valid for stack-only code.
  Converting from WebAssembly recovers arm bindings from leading arm-local
  `let` / `_ = _` statements.
- An arm of a `match`, `dispatch` or `try` that reaches its end now leaves the
  construct, like a branch of an `if`, and the values it leaves are the
  construct's result: `let r = match v { p: &point => { p.x; } _ => { 0; } };`.
  It used to run on into the next arm, so leaving took a labelled block around
  the construct and a branch at the end of each arm. To keep that behaviour,
  end the arm with `fallthrough;` (`fallthrough` is now a keyword). `match` and
  `dispatch` also take a label and a result type, as `if` does:
  `'m: match v => i32 { … }`, `dispatch k [ … ] => i32 { … }`. Converting from
  WebAssembly folds a block that the arms of a `match` or `dispatch` branch to
  into the construct, which then produces the value.
- A float-to-integer conversion that traps when the value is out of range is
  now a method, `f.trunc_i32_s()` (and `trunc_i32_u`, `trunc_i64_s`,
  `trunc_i64_u`), instead of `f as i32_s_strict`. The `as` conversions always
  saturate. The old spelling is an error, with a hint naming the method.
- `a && b` and `a || b` are the logical and and or. They evaluate `b` only
  when needed, and are true when non-zero, like any condition: `a && b` is
  `0` or `b`, and `a || b` is `1` or `b`. WebAssembly has no instruction for
  them, so they compile to an `if`, and converting a WebAssembly module shows
  `if a { b } else { 0 }` as `a && b` and `if a { 1 } else { b }` as `a || b`.
  In the condition of an `if` with no `else`, or of a `while`, `a && b`
  compiles to two nested `if`s, which skips building the `0` or `1`, and
  converting a module shows nested `if`s of that kind as `if a && b { … }`.
- `~x` is the bitwise complement of an integer, as in C: `~5` is `-6`.
  WebAssembly has no complement instruction, so `~x` compiles to `x ^ -1`,
  and converting a WebAssembly module now shows `x ^ -1` as `~x`.
- A struct subtype must keep the names its supertype gives the inherited
  fields: `type b: a = { y: i32 }` where `a` is `{ x: i32 }` is now an error,
  so a field has one name in all the subtypes of a type and `v.x` names it
  whatever the type of `v` in the hierarchy. Converting a WebAssembly module
  whose subtype renames an inherited field gives the field its supertype's
  name instead, and renames a clashing field of the subtype's own; only the
  names change.
- A continuation can no longer be cast with `as`: it carries no runtime type,
  so `(c as &k0).resume()` is now an error whose hint gives the ascription
  `(c : &k0)`, which means the same. Converting from WebAssembly writes the
  ascription, including a continuation's typed null, `(null : &?k)`.
- Converting from WebAssembly writes a typed null, the type it gives a
  function reference, struct or array to name a call's or a field access's
  type, and the width it gives a number, as an ascription: `(null : &?t)`,
  `(r : &?ft)(x)`, `(0 : i64)`, instead of a cast with `as`. Such a type annotation lowers to no instruction, so a kept one no
  longer compiles to a `ref.cast` the module never had, and an `as` in
  converted code is always a cast of the module's own. The annotations are
  kept or dropped as before.
- Converting from WebAssembly now keeps a module's `ref.cast` even when the
  types make it redundant, such as an upcast: it used to drop it, as it could
  not be told from the casts the conversion added itself, which now are
  ascriptions. A redundant cast of a hole `_` may still be dropped.
- A block, `if`, `loop` or `try` whose result type is left unwritten and that
  never completes, its value going to an enclosing label instead, now takes
  the type of the block it ends, wherever that block is: for instance
  `'h: do { try { throw e(); } catch [e & -> 'h] }` as a call argument, a
  binding's initializer or a function's value. It was accepted only as an
  operand of `resume`, `suspend` or `cont.bind`.
- A narrow memory load now needs a cast saying whether it is signed, as a
  packed array or struct read already did: write `m.load8(p) as i32_u` (or
  `as i32_s`), not `let v = m.load8(p)`. A bare load used to be read as
  unsigned when nothing else gave it a type, yet was rejected where an `i32`
  was expected. Code relying on that default needs the cast added.

### Command line

- `wax format` and conversion to Wax now write a conditional with spaces,
  `c ? a : b`, as the documentation does, instead of `c?a:b`.

### Warnings

- `nullable-access`, hidden by default: a field or array access through a
  nullable reference, which traps if the reference is null. Turn it on with
  `-W nullable-access=warning` to have every such access tested first.
- `upcast`: a reference cast `e as t` where `e` already has type `t` or a
  subtype of it always succeeds, yet still runs a check. Shown by default,
  with a fix that writes the ascription `(e : t)` instead. It was part of
  the hidden `redundant-operation`.
- `loop-runs-once`: a `loop` that nothing branches back to runs its body once.
  It replaces `unused-label` for a labelled loop, and also fires on WebAssembly
  text, so a build using `-W all=error` may now stop on it.
- `call-order`: an expression evaluated after an operand written to its right —
  a call through a function reference, a table or a continuation, a descriptor
  in `{descriptor(d)| …}` or `br_on_cast`/`br_on_cast_fail`, or a struct field
  written out of declared order — where the late expression has a side effect
  and the earlier-evaluated operand has one or may trap. Wax only.
- `eager-select` now also warns when a `?:` condition has side effects that
  interact with a branch (assigning a local the branch reads, or calling while
  a branch reads a mutable global), because `select` evaluates both branches
  before the condition. Wax only.
- `bitwise-condition`: in a condition such as `(a < b) & y`, the test is 0 or
  1, so only the lowest bit of `y` counts. Hidden by default, since it cannot
  tell a flag variable that only holds 0 or 1 from other values. Wax only.
- `dead-code` now reports, for WebAssembly text, code made unreachable in
  every configuration when that code is a conditional annotation, or follows
  one: `(@if $p (@then (return …)) (@else (return …)))` followed by another
  `(@if …)`, say. It was reported for the same code in Wax but not in its WAT
  form, as each configuration saw a different first unreachable instruction.
- `dead-code` no longer reports a conditional branch as selected by no
  configuration when the module has too many configurations to check them all
  (`truncated-coverage`) and only an unchecked one selects it.
- `truncated-coverage` is reported once by a conversion between Wax and
  WebAssembly. It was reported twice, as the module is checked both before and
  after it is converted.

### Diagnostics

- The hint of the `bitwise-condition` warning now also suggests `&&`.
- An arm of a `match` or `try` that finishes without the value the next arm
  takes, or with a value of the wrong type, now says that it runs on into
  that arm and what the arm takes, with a note pointing at it. It used to
  report "Expecting 1 returned value(s) from the stack", for a `match` at its
  closing brace, or "This value remains on the stack".
- Using `/`, `<`, `<=`, `>` or `>=` on integers now comes with a hint naming
  the signed and unsigned forms (`<s` or `<u`, `/s=` or `/u=` for `/=`).
- `x /scale`, which reads as `x /s cale`, now says to put a space after the
  operator when `scale` is a name in scope. An operator whose operand already
  failed to type no longer adds a second error.
- A select or an `if` with an uncast 8- or 16-bit read as a branch, such as
  `c ? m.load8(p) : 1`, now reports the missing cast instead of saying the
  branches have no common supertype.
- A hole `_` used as the function of a call through a reference, as a
  continuation, or as a struct descriptor, while a later operand such as
  `arg()` in `_(arg())` produces a value, now explains that this operand is
  evaluated before the hole, points at the hole, and suggests binding its
  value with `let`. It used to say only "This expression occurs before a
  hole".
- A conversion missing its signedness, such as `x as f64` on an `i32`, now
  gets a hint suggesting the signed and unsigned forms, here `as f64_s` and
  `as f64_u` (#16).
- A type mismatch among several values checked together, such as the results
  of a tail call against the function's, now says which value it is about
  ("Value 1 of this expression has type …"), so two identical mismatches are
  no longer reported as the same line twice.
  The WAT validator now does the same ("expecting type 'i32' for value 1"),
  where the values have no place of their own to be reported at, such as a
  `br_table` target's.
- An `is` test against an unbound type reports it once.
- A chain of misplaced `on` handler clauses, as in `f() on [t -> 'h] on [t ->
  'h]`, is reported once, at the innermost clause. Each clause of the chain
  used to report the same error.
- Converting a module without resolving its conditional annotations now
  reports an operation whose instruction depends on a type that differs
  between configurations, such as `x + x` on a conditional alias that stands
  for `i64` in one and `i32` in another: "This operation … has no single
  WebAssembly form", at the whole operation. It used to fail with a type
  mismatch against a type the code never wrote. This covers the operators,
  compound assignments, numeric conversions, methods such as `x.sqrt()`, and
  memory stores, with or without an alias, and a cast of a value whose
  instructions differ between configurations: `x as &t` where `x` is an
  `extern` reference in some configurations only (it is converted there), `x
  as &any` where a non-null `x` is nullable in some (its result is checked
  there), `x as i32_s` where `x` is an `&i31` in some (it needs no `ref.cast`
  there). A literal whose type differs between configurations is reported the
  same way when no alias says so, for instance one passed to a function
  declared with an `i64` parameter in one branch and an `i32` one in the
  other.
- The same goes for a block whose result type is left unwritten, a local or
  global declared without a type, or a selection `c ? a : b` of references,
  when the type it gets differs between configurations and no alias names it:
  `let y = x!` on a conditional alias `x` (the non-null type has no alias),
  `let y = f()` where `f` returns `i64` in one branch and `i32` in the other,
  or `let g = f`, a reference to that function.
  (Where one of the types is a supertype of the others, the declaration takes
  it instead; see Fixes.) The message says which declaration it is about, and
  writing its type with an alias fixes it.
- So does an instruction whose type comes from a value whose type differs
  between configurations: a struct or array access, a call through a function
  reference, a continuation instruction, or a struct, array or string built
  without naming its type, for instance `x[0]` on a conditional alias that
  stands for `&a` in one configuration and `&b` in another.
- A literal passed to `cont.bind`, `resume` or `switch` for a parameter
  declared with a conditional alias now takes that alias, as one passed to a
  call does, so the error for it names the alias.

### Fixes

- `wax format` no longer writes a space after the `[` of a `try ... catch`
  handler list: it now prints `catch [e -> 'l]`, not `catch [ e -> 'l]`.
- An ascribed hole is now checked against the value it stands for.
  `(1.0 : f32); (_ : f64) as f32`, `x; (_ : &s).f` with `x` of another
  struct type, and a nullable `x` returned as `x; (_ : &any)` passed
  `wax check` but compiled to invalid Wasm; they are now rejected. A literal
  there takes the ascribed type, so `1; (_ : f64)` now compiles to an `f64`
  constant instead of an invalid `i32` one.
- An operation on a value of a type alias and a number such as the result
  of `!`, as in `f() | !y`, no longer gives that alias to every such number
  in the module. A module whose aliases stand for the same type in every
  configuration could be rejected when converted unresolved, as having a
  block with no single WebAssembly form.
- An active element segment whose element type does not fit its table's,
  such as `&?func` elements for a `&func` table, is now rejected. It used to
  pass `wax check`.
- A local declared with neither a type nor an initial value, `let v;`, is
  now reported. It used to pass `wax check`, leave `v` unbound, and crash the
  conversion; so did `let _;`, which is now reported as having nothing to
  discard.
- `m.load8(p); _ as i64_s` ignored the signed cast on the hole and read the
  byte 0xFF as 255 instead of -1. An 8- or 16-bit read left on the stack for a
  hole is now rejected until it says whether it is signed, which also removes
  an internal error on `m.load8(p); _ as i32_s` and on the same form with a
  packed array or struct read.
- A packed array element or struct field read without a signedness is now
  rejected when it reaches a binding through a block, a branch to a label or
  a multi-value `let`, as it already was when bound directly. It used to pass
  `wax check` and then make the conversion fail on its own output.
- A block whose result type is left unwritten now takes it from a
  `br_on_non_null` whose operand is known only as a reference, such as
  `null!`. The block was inferred to return no value, so decompiling some
  valid WebAssembly gave Wax that did not compile.
- A function whose result type is not bound, or is not a value type (such as
  `-> string` written for `-> &string`), no longer crashes `wax` with an
  internal error; the faulty result type is reported (#17).
- A struct or array access on a value whose type differs between
  configurations, `&s1` in one and its subtype `&s2` in another (a conditional
  alias, or a function declared differently in each branch), now converts
  without resolving the conditionals whichever branch defines which. It named
  the type the first branch gives the value, so it was rejected with a type
  mismatch when that was the subtype. A local, a global, a block result or a
  selection `c ? a : b` whose type is left unwritten and differs that way is
  likewise declared with the supertype. Where a configuration needs the
  narrower type, what the access reads (a field the subtype refines) or the
  declared value, the construct is reported as having no single WebAssembly
  form, instead of a type mismatch in the converted module.
- A `match`, `br_on_cast` or `br_on_cast_fail` on a value of a conditional
  alias, testing a type or a descriptor, now converts without resolving the conditionals when the alias stands
  for different reference types, for instance `&eq` in one configuration and
  `&?eq` in another. The cast took its source type from one configuration,
  so the conversion was rejected wherever that type was too narrow; it now
  takes a type that holds in all of them. When the value the cast leaves on
  failure, typed from that wider type, does not fit where it goes in some
  configuration (a nullable value sent to a `&any` label), the cast is
  reported as having no single WebAssembly form, instead of a type mismatch
  in the converted module.
- Constructing a struct with a descriptor, `{descriptor(d)| ...}`, now requires
  the descriptor to be an exact reference (`&!t`), as the documentation
  states. A non-exact one was accepted by `wax check`, and the conversion then
  failed to validate.
- A type may have at most 63 supertypes, transitively. Deeper hierarchies were
  accepted in Wax, WAT and binary input alike, producing modules that engines
  reject.
- A 33-bit signed integer (`s33`) in a Wasm binary — a heap-type or block-type
  index — now accepts the full 32-bit unsigned index range (`0` to `2^32 - 1`).
  Indices from `2^31` to `2^32 - 1` were rejected as "integer too large".
- The value a `resume`, `resume_throw`, `resume_throw_ref`, `suspend` or
  `switch` delivers now has the alias it is declared with, as a call result
  already did, so a block or a local whose type is inferred from it takes that
  alias. Converting a module with a conditional alias gave such a block a
  type that held in every configuration but was not the one `-D` gave it.
- A block or `if` whose result type is left unwritten now takes the alias of
  the type its context declares: a function's result, a call argument, a
  struct field or an array element written with an alias. Before, converting
  a module with a conditional alias gave such a block a type that held in
  every configuration but was not the one `-D` gave it, so the two disagreed.
- A module with several conditional exports or starts now converts between
  WAT and Wax. Each condition was not always checked on its own, so a valid
  module could be rejected with a duplicate export or start reported in a
  configuration where none existed: for instance, an `(@if …)` export of one
  function next to an `(@if …)`/`(@else …)` pair exporting the same name from
  two others, or two `#[export …, if …]` with different conditions on one
  function.
- Converting a module with conditional annotations between WAT and Wax could
  type a branch in a configuration that does not select it, and so reject a
  valid module. A branch reachable only in a combination of conditions the
  earlier conditionals did not lead to, such as a function under
  `(and (not $a) (not $b))` after definitions under `$a` and under `$b`, or an
  `(@else …)` branch following an `(@if $c …)` with no else, was typed against
  the other branches' definitions.

### Documentation

- The language guide now explains the `_s` and `_u` conversion suffixes, and
  that converting a float to an integer saturates unless the cast ends in
  `_strict` (#16).
- The Wasm correspondence table gave `as i32_s` for `i32.trunc_f32_s`; the
  right spelling is `as i32_s_strict`, since `as i32_s` saturates.
- The Wasm correspondence page gave `return` instead of `become` for
  `return_call_indirect`, and claimed a block without a type may omit `do`
  (a bare `{ ... }` is a struct literal). The guide now says that a function
  reference with a function type is called directly, a cast being needed only
  from `&func` or `&?func`. The WAT of the `find_first_zero` example now
  validates, and two broken links are fixed.
- The guide claimed `dispatch` arms must be listed in reverse index order. Any
  order works: it is the fall-through order, and the bracket alone decides
  which arm an index reaches. The examples now list their arms in index order.
- The guide now shows how a branch passes values (`br 'l v`,
  `br_if 'l (v, cond)`), lists every construct a label can name, including a
  `while` and a function body, and says that a call through a function
  reference or a table evaluates its arguments first. It no longer says that
  a `match` arm must leave the `match`, or that a labelled `try` cannot be
  used as an expression; both were wrong. Smaller fixes to the cheatsheet and
  the conditional compilation section.

## 0.3.0

### Language

- Value-type aliases: `type word = i64;` in Wax, `(@type $word i64)` in WAT,
  names a value type that can then be used wherever a value type is expected
  (`(@type $word)` in WAT). Defined differently in the branches of an `#[if]`
  or `(@if …)`, an alias stands for a different type in each configuration,
  so code that only passes such values around no longer has to be written
  once per configuration. A value read from a declaration written with an
  alias has the alias's type, so a local whose type is inferred from it is
  declared with the alias, and editors show the alias. The `unused-field`
  warning reports an alias nothing reachable uses. Aliases convert
  between Wax and WAT, conditional ones included. Compiling to the binary
  format, or `--desugar`, replaces them by the types they stand for.
- A type may no longer be named after a packed storage type or a conversion
  target (`i8`, `i16`, `i32_s`, …), as it already could not be named after a
  value type; the conversion from WAT renames such a type.
- A conditional-compilation variable must now be named by a valid Wax
  identifier, in WAT (`(@if $name …)`) and with `-D`. A name that is not one,
  such as `$portable-int`, used to be accepted but could not be converted to
  Wax. A keyword is a valid name, and Wax now accepts it in a condition
  (`#[if(loop)]`).

### Command line

- New `--try-table` flag: rewrite the legacy exception-handling instructions
  (`try` with `catch`/`catch_all`) into the standard `try_table`, for engines
  and tools that only accept the current exception-handling proposal. It works
  on any input, including WAT and Wasm files using legacy exceptions; on a
  Wax-to-Wax conversion, each `try_legacy` becomes a structured `try`.

### Diagnostics

- A syntax error that expects one of two things no longer puts a comma before
  "or": it now reads "expecting ';' or '}'".

### Editors

- Completion offers a name defined in several branches of a conditional
  annotation once, with each definition's detail: a function defined with an
  `i64` result in one branch and an `i32` one in the other shows
  `fn() -> i64 | fn() -> i32`, where only the first was shown.

### Fixes

- `--faithful` no longer rejects a module that converts a non-null value
  with `extern.convert_any` or `any.convert_extern` and uses the result
  where a non-null reference is expected (a `(ref extern)` function result,
  for example): the conversion's result was typed nullable.
- A legacy `try` taking block parameters is no longer rejected when it has a
  `catch_all` handler: the handler was wrongly expected to receive the
  parameters, which the body consumes.
- A legacy `try` taking block parameters in expression position is now
  reported as an error, as a block, loop or `if` there is, instead of
  crashing the type checker.
- A structured `try` without a result type now takes it from its context, as
  `try_legacy` does: a value it yields as a function's result, for example, is
  no longer typed `i32` when the function returns `f32`, which made a literal
  in dead code after a `throw` a type error.
- Converting a Wax module without resolving its conditional annotations no
  longer reads the wrong field when a field access, outside a conditional, is
  on a value whose struct type differs between the branches and has the field
  at a different position (a subtype that renames an inherited field). The
  access is now rejected, as it has no single WebAssembly form; `-D` or an
  access in each branch converts.
- Converting WAT or Wasm to Wax no longer changes which field a `struct.get`
  or `struct.set` reads or writes when the value's type is a subtype that
  names the field differently (or names another field the same): the
  receiver is ascribed the instruction's type, `(x : &?s1).f`, so the field
  is looked up there.
- Converting WAT or Wasm to Wax no longer fails with "Decompiler width
  invariant violated" when code outside a conditional annotation reads a
  value whose type differs between its branches: a call to a function, or
  through a function type, declared with an `i64` result in one branch and an
  `i32` one in the other, a global or a struct field declared likewise.
- Converting between WAT and Wax no longer fails with "This reference resolves
  to nothing" when a struct type is declared in both branches of an `(@if …)`
  (or `#[if]`) with different fields. Each branch now uses its own field names.
- Converting WAT or Wasm to Wax no longer fails with "The label '…' is not
  bound" when a block holds a type-test chain (`br_on_cast_fail`, `br_on_cast`
  or `br_on_null`) whose code branches to the block's label again, for example
  two `br_on_cast_fail` to the same block. Such blocks now stay as blocks
  instead of being turned into a `match`. The same conversion also no longer
  fails with "The variable '…' is not bound", or silently produces code that
  computes a different result, when a local set by such a type test is used
  again outside it (by a second test, or on the next iteration of a loop).
- Converting WAT or Wasm to Wax no longer fails with "The label '…' is not
  bound" on a loop whose label is the target of a `try_table` catch clause or
  of a branch that skips the loop's final update, nor with "This expression
  occurs before a hole" on a `try_table` whose caught value feeds a compound
  assignment such as `x += …`.
- The npm package, the VS Code extension and the playground no longer crash
  with "Maximum call stack size exceeded" on a Wax module with tens of
  thousands of top-level items, such as one decompiled from a large Wasm
  binary.

### Performance

- Type-checking a large module is much faster when many functions use the same
  type or helper, as in code generated by compilers such as wasm_of_ocaml.
  Converting a 2.8 MB Wasm binary to Wax, or back, went from about 2.5 minutes
  to about 12 seconds.

### Library

- `Wax.output_binary` takes a `?label_names` argument; passing `false` leaves
  label names out of the `name` section. Binaryen's `wasm-opt` does not know
  this subsection and warns about it.
- `Wax.wat_to_binary` and `Wax.wax_to_binary` take `?try_table`, the
  embedding counterpart of `--try-table`.

## 0.2.0

### Language

- The final `;` of a block is now optional. Writing it still does not discard
  the statement's value, and the formatter keeps emitting the canonical
  trailing `;`.
- New parenthesized type ascription `(e : t)`. It asserts a type instead of
  converting to it: the operand's type must already be a subtype of `t`, the
  expression compiles to nothing, and an ascription that does not hold is a
  compile-time error. Use it to pin a literal's width, or to widen a reference
  without a runtime cast.
- The [compilation-hints
  proposal](https://github.com/WebAssembly/compilation-hints) is supported and
  preserved through every conversion, with no feature flag: `#[freq = n]`,
  `#[never_opt]`, `#[always_opt]` and `#[targets(f: 0.73, …)]` prefixing an
  expression, and `#[priority = n]`, `#[optimization = n]` and `#[run_once]` on
  a function.
- A hole `_` is now rejected, with an explanation, as a `match` scrutinee, a
  `dispatch` index or a `while` condition. Those positions desugar to a nested
  block, where a hole draws from the block's own stack and could never pick up
  the intended value.
- `custom-descriptors` follows two upstream rule changes: a type and its
  descriptor must agree on finality, and the "L" subtyping rule is gone. Exact
  allocation types are now gated on the feature as well.
- `compact-import-section` treats the text form as authoritative for import
  layout. A Wax `import "m" { … }` block (or a WAT `(import "m" (item …) …)`
  group) lowers to a compact entry, a one-item block flattens to a plain
  import, and imports written separately are never merged. A binary input,
  which has no authorial layout, still gets its runs of same-module imports
  coalesced. The shared-type text form cannot bind identifiers, so a group
  whose items carry names takes the one-type-per-item form and the binary
  encoder restores the shared-type encoding.
- A module name annotation is rejected inside a `#[if]` / `(@if)` conditional,
  since the name applies in every configuration.
- A branch-hint annotation is accepted on a folded operand in WAT.

### Command line

- New `--faithful`: decompile without the stream-reshaping recoveries, so a WAT
  or Wasm module converted to Wax recompiles with the same reachable
  instruction structure. Wax output only. The new
  [Round-Tripping](https://ocsigen.org/wax/correspondence/round_trip.html)
  page states the contract and the few inert divergences that remain.
- `--desugar` now synthesizes the declarative element segment that Wax's
  lenient reader lets a module omit, so the output passes strict spec
  validation, including after resolving conditionals with `-D`. The
  `metadata.code.*` hint annotations are real WebAssembly text and are kept.
- `--error-format human` appends the warning's `-W` name to the header
  (`Warning [unused-local]:`). With `json`, a diagnostic carrying a
  machine-applicable fix gained an `edit` object, and syntax errors now emit
  `hint`, `related` and `edit` like every other diagnostic.
- `--source-map` is rejected as a usage error when the input is a Wasm binary,
  which carries no source to map.
- New developer `--debug` categories `width-check` and `width-record`, self
  checks on the decompiler's numeric-width recording.

### Warnings

- `unused-field` and `unused-import` now ask reachability from the module's
  roots rather than the mere presence of a reference, so a dead cycle of
  mutually recursive functions or types is reported. They span every named
  index space: functions, globals, memories, tables, tags, types, and passive
  data and element segments.
- New `unnecessary-mut` (shown by default): a module-defined, non-exported
  global declared mutable that no assignment ever targets, so it could be a
  `const`.
- New `confusable-unicode` (shown by default): a "Trojan Source" bidirectional
  control character in a string the module carries (an export or import name, a
  string literal, a data segment), which can make the source read differently
  than it runs.
- New `suggestion` group, hidden by default and reported at a distinct
  Suggestion severity, each entry carrying a machine-applicable rewrite:
  `compound-assignment` (`x = x + e` to `x += e`), `field-punning` (`{x: x}` to
  `{x}`) and `redundant-annotation` (a type the inference already pins).
- `dead-code` also reports a `#[if]` / `(@if)` branch that no configuration can
  select.
- Quick-fix edits are attached to `unused-local`, `unused-label`, `precedence`
  and redundant casts, so editors can offer them.
- `cast-always-fails` reports only the innermost cast of a chain, where the fix
  belongs.
- Fewer false positives: float arithmetic identities, `x - x` on floats,
  `any`/`extern` conversions, a leading sign on a constant operand, and SIMD
  vector methods now classified as effect-free. Constant expressions are linted
  too, not just function bodies.

### Diagnostics

- Parser error messages are regenerated by `stele`, a message generator
  vendored with the repository, and are golden-tested. They name the construct
  under repair, underline the right token, and fall back to hand-written
  wording for the states heuristics cannot serve.
- Syntax errors carry a structured payload, and a parse that recovery repairs
  by inserting a token (a missing `;` or operand) offers that insertion as a
  fix.
- Better locations throughout: `br_table` targets, block parameters and
  results, a missing block argument, the arms of an `if` and of a structured
  `try`, the intrinsic name in an arity error, a non-function callee at the
  call site, a missing `;` at the end of the previous lexeme.
- A duplicate binding, export or dispatch arm now reports where the previous
  one was.
- Error cascades are cut: a failed cast, a failed arithmetic operand, a local
  whose declared type is unresolved, and a chained or nested type error each
  report once instead of at every level.

### Editors

- Machine-applicable suggestions are served as `textDocument/codeAction` quick
  fixes over LSP, mirroring the VS Code code-action provider.
- Contextual type completion: value and heap types in Wax, and types in WAT
  buffers.

### Fixes

- Silent miscompilations in both directions of the Wax/Wasm conversion, most of
  them numeric-width drift: a decompiled expression could recompile at a
  different width than the original opcode stated. The decompiler now records
  the type each source opcode states and the type checker pins any value that
  would otherwise come back at the wrong width.
- A shadowing `let`'s initializer is kept in the outer scope.
- A call through a struct's function-pointer field is no longer rejected when
  the field's name is also a built-in method's (`copy`, `length`, `switch`, a
  SIMD lane operation). The type checker chose the intrinsic by name and
  argument count, while the lowering had always chosen by the receiver's type.
  Field names come from the name section, so a decompiled module could carry
  one and produce Wax that did not compile back.
- Conditional modules: entities referenced only inside an `(@if)` body are
  converted, imports are hoisted, and every configuration is checked as a whole
  rather than through a separate specializer.
- A memory's minimum is derived from its custom page size.
- A bare `(type N)` blocktype naming an implicit type resolves.
- Generated labels no longer clash with `dispatch` and `match` arm labels.
- Crash on `become` of a binary intrinsic method, plus several crashes and a
  hang in typer error recovery.
- Writing a large Wasm binary no longer overflows the stack, and lowering
  nested calls no longer blows up exponentially.
- Inputs that were wrongly accepted are now rejected: a `br_on_cast` flags byte
  outside `0..3`, overlong tag bytes, degenerate import groups, a non-finite or
  over-long hint payload, a `br` value that violates the block's result type,
  and a table with a non-nullable element type written with an inline element
  list, whose active segment fills the table at instantiation but leaves the
  table itself without a default. An out-of-f32-range float literal takes type
  `f64`.
- A decompiled block (`do`, `if`, `loop`, `try`) whose value is left on the
  stack for a later statement keeps its result type. Two annotations that were
  each redundant on their own — the block's result, and the cast pinning the
  same type — were both dropped, and the Wax that came out no longer compiled.
- Decompiled dead code no longer gains a `ref.cast`, or a stray
  `extern.convert_any`, on the way back. The decompiler pins the type of an
  operand it cannot see, and those pins were landing on a neighbouring value
  instead of on the hole they were meant for, where they turned into real
  instructions. Affected a `ref.cast` into the extern hierarchy, both
  `extern`/`any` conversions, a `call_ref` callee, a field or element access
  receiver, `array.len` and `i31.get_s`.
- A conditionally-compiled module no longer defeats the decompiler's type
  pins. Where a pin sat over a value whose type the decompiler could not read,
  behind an `#[if]` it could take a value one of the branches had pushed —
  producing Wax that either did not compile back or gained a stray
  `extern.convert_any`.
- Output fixes: an empty blocktype uses the `0x40` shorthand, funcidx element
  segments encode `(ref func)` rather than `funcref`, an empty name-section
  entry names nothing, and data strings are split at word boundaries.
- Formatting fixes: an empty block body beside a following clause, `rec` groups
  and catch arms always broken across lines, `(do &t { x; }[0] = 1)`, and more
  faithful preservation of comments and of annotations the tokenizer does not
  interpret.

### Performance

- The pretty-printer streams straight to the output channel instead of building
  a document tree, and an in-house `Printer` replaces `Format` throughout.
- An O(n²) in the binary-to-text path is gone, trivia tables are keyed on byte
  offsets, and several hot traversals are allocation-free.

### Library

- `wax-lib` depends on `cmdliner`, and now needs menhir 20260122 or later:
  the parser and its error messages are built with options that release
  introduced.
- `Driver.to_binary` reports a failed lowering (a conditional that survived
  specialization, an unresolved reference) as a located diagnostic instead of
  letting an exception escape to the embedder.
- The embedding API can turn the unused-declaration warnings off.
- `Parsing` and `Parser_error_runtime` moved to `lib-utils`, `Naming` to
  `lib-conversion`.

### Documentation

- A browser [playground](https://ocsigen.org/wax/playground.html): write
  Wax, see the WAT and the diagnostics live, with no install.
- A `wax` agent skill under `skills/wax/`, for coding assistants that read the
  `SKILL.md` format (`npx skills add ocsigen/wax`).
- `opam install wax` is documented now that both packages are in
  opam-repository.

## 0.1.0

- Initial release of the Wax toolchain: bidirectional conversion between Wax,
  WebAssembly text (WAT), and WebAssembly binary, with formatting, type
  checking, a language server, and the supporting libraries (`wax-lib`).
