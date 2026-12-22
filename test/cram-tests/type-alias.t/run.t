A value-type alias names a value type: [(@type $t v)] defines it in WAT and
[(@type $t)] uses it wherever a value type is expected; Wax writes
[type t = v;] and a bare [t]. Defined under a conditional annotation, an alias
stands for a different type in each configuration, so code that only moves
such values around is written once.

Each configuration of the module is checked.

  $ wax check nativeint.wat

Resolving the conditional keeps the alias in text output, and expands it in
the binary format.

  $ wax -D portable_int=true -f wat nativeint.wat
  (@type $nativeint i64)
  (import "nativeint" "Nativeint_val"
    (func $Nativeint_val (param (ref eq)) (result (@type $nativeint)))
  )
  (import "nativeint" "caml_copy_nativeint"
    (func $caml_copy_nativeint (param (@type $nativeint)) (result (ref eq)))
  )
  (type $digits (array (mut (@type $nativeint))))
  (func $id (export "id") (param $v (ref eq)) (result (ref eq))
    (local $n (@type $nativeint))
    (local.set $n (call $Nativeint_val (local.get $v)))
    (call $caml_copy_nativeint (local.get $n))
  )
  (func $digit (export "digit") (param $d (ref $digits)) (result (ref eq))
    (call $caml_copy_nativeint (array.get $digits (local.get $d) (i32.const 0)))
  )
  $ wax -D portable_int=false -f wasm nativeint.wat -o nativeint.wasm
  $ wax -f wat nativeint.wasm
  (type $digits (array (mut i32)))
  (type (func (param (ref eq)) (result i32)))
  (type (func (param i32) (result (ref eq))))
  (type (func (param (ref eq)) (result (ref eq))))
  (type (func (param (ref $digits)) (result (ref eq))))
  (import "nativeint" "Nativeint_val"
    (func $Nativeint_val (param (ref eq)) (result i32))
  )
  (import "nativeint" "caml_copy_nativeint"
    (func $caml_copy_nativeint (param i32) (result (ref eq)))
  )
  (func $id (param $v (ref eq)) (result (ref eq))
    (local $n i32)
    local.get $v
    call $Nativeint_val
    local.set $n
    local.get $n
    call $caml_copy_nativeint
  )
  (func $digit (param $d (ref $digits)) (result (ref eq))
    local.get $d
    i32.const 0
    array.get $digits
    call $caml_copy_nativeint
  )
  (export "id" (func $id))
  (export "digit" (func $digit))

Desugaring expands the aliases into plain WebAssembly text.

  $ wax -D portable_int=true --desugar -f wat nativeint.wat
  (import "nativeint" "Nativeint_val"
    (func $Nativeint_val (param (ref eq)) (result i64))
  )
  (import "nativeint" "caml_copy_nativeint"
    (func $caml_copy_nativeint (param i64) (result (ref eq)))
  )
  (type $digits (array (mut i64)))
  (func $id (export "id") (param $v (ref eq)) (result (ref eq))
    (local $n i64)
    (local.set $n (call $Nativeint_val (local.get $v)))
    (call $caml_copy_nativeint (local.get $n))
  )
  (func $digit (export "digit") (param $d (ref $digits)) (result (ref eq))
    (call $caml_copy_nativeint (array.get $digits (local.get $d) (i32.const 0)))
  )

A conditional alias has no single expansion, so desugaring needs -D.

  $ wax --desugar -f wat nativeint.wat
  Error: A conditional annotation cannot be desugared to plain WebAssembly text.
   ──➤  nativeint.wat:2:3
  1 │ (module
  2 │   (@if $portable_int
    · ╭─^
  3 │    (@then (@type $nativeint i64))
    · │
  4 │    (@else (@type $nativeint i32)))
    · ╰────────────────────────────────^
  5 │   (import "nativeint" "Nativeint_val"
  6 │     (func $Nativeint_val (param (ref eq)) (result (@type $nativeint))))
  Hint: Resolve the conditionals with -D/--define.
  [128]

WAT and Wax round-trip with their aliases, conditional ones included: Wax
declares an alias-typed local with its alias, keeping it valid in every
configuration.

  $ wax -f wax nativeint.wat | tee nativeint.wax
  #[if(portable_int)]
  {
      type nativeint = i64;
  }
  #[else]
  {
      type nativeint = i32;
  }
  import "nativeint" {
      fn Nativeint_val(&eq) -> nativeint;
      fn caml_copy_nativeint(nativeint) -> &eq;
  }
  type digits = [mut nativeint];
  #[export]
  fn id(v: &eq) -> &eq {
      let n: nativeint = Nativeint_val(v);
      caml_copy_nativeint(n);
  }
  #[export]
  fn digit(d: &digits) -> &eq {
      caml_copy_nativeint(d[0]);
  }
  $ wax -f wat nativeint.wax
  (@if $portable_int
    (@then (@type $nativeint i64))
    (@else (@type $nativeint i32))
  )
  (import "nativeint" "Nativeint_val"
    (func $Nativeint_val (param (ref eq)) (result (@type $nativeint)))
  )
  (import "nativeint" "caml_copy_nativeint"
    (func $caml_copy_nativeint (param (@type $nativeint)) (result (ref eq)))
  )
  (type $digits (array (mut (@type $nativeint))))
  (func $id (export "id") (param $v (ref eq)) (result (ref eq))
    (local $n (@type $nativeint))
    (local.set $n (call $Nativeint_val (local.get $v)))
    (call $caml_copy_nativeint (local.get $n))
  )
  (func $digit (export "digit") (param $d (ref $digits)) (result (ref eq))
    (call $caml_copy_nativeint (array.get $digits (local.get $d) (i32.const 0)))
  )

An alias may stand for reference types of different hierarchies, here an
[externref] or a reference to a byte array, and be used as a struct field or a
parameter, the code specific to one representation going under the
conditional.

  $ wax check strings.wat
  $ wax -f wax strings.wat | tee strings.wax
  type bytes = [mut i8];
  #[if(use_js_string)]
  {
      type str = &?extern;
  }
  #[else]
  {
      type str = &bytes;
  }
  type custom_operations = { id: str, len: i32 };
  #[if(use_js_string)]
  {
      import "js"
      #[import = "length"]
      fn str_length(&?extern) -> i32;
  }
  #[else]
  {
      fn str_length(s: &bytes) -> i32 {
          s.length();
      }
  }
  #[export]
  fn ops_length(o: &custom_operations) -> i32 {
      str_length(o.id);
  }
  fn nat(x: str) -> i32 {
      #[if(use_js_string)]
      {
          return !x;
      }
      #[else]
      {
          return x.length();
      }
  }
  $ wax -f wat strings.wax -o strings-rt.wat
  $ wax check strings-rt.wat
  $ wax -D use_js_string=true -f wasm strings.wat -o strings.wasm
  $ wax -f wat strings.wasm
  (type $bytes (array (mut i8)))
  (type $custom_operations (struct (field $id externref) (field $len i32)))
  (type (func (param externref) (result i32)))
  (type (func (param (ref $custom_operations)) (result i32)))
  (import "js" "length" (func $str_length (param externref) (result i32)))
  (func $ops_length (param $o (ref $custom_operations)) (result i32)
    local.get $o
    struct.get $custom_operations $id
    call $str_length
  )
  (func $nat (param $x externref) (result i32)
    local.get $x
    ref.is_null
    return
  )
  (export "ops_length" (func $ops_length))

A select typed with an alias keeps that type as an ascription in Wax: the
alias stands for a number in one configuration and a reference in the other.

  $ wax -f wax select.wat | tee select.wax
  #[if(p)]
  {
      type n = i64;
  }
  #[else]
  {
      type n = &?s;
  }
  type s = { f: mut n };
  #[export]
  fn f(x: n, y: n, c: i32) -> n {
      let l: n =
          do n {
              x;
          };
      (c ? l : y : n);
  }
  $ wax --faithful -f wax select.wat | grep 'c ? l'
      (c ? l : y : n);
  $ wax -f wat select.wax
  (@if $p (@then (@type $n i64)) (@else (@type $n (ref null $s))))
  (type $s (struct (field $f (mut (@type $n)))))
  (func $f (export "f")
    (param $x (@type $n)) (param $y (@type $n)) (param $c i32)
    (result (@type $n))
    (local $l (@type $n))
    (local.set $l (block (result (@type $n)) (local.get $x)))
    (select (result (@type $n)) (local.get $l) (local.get $y) (local.get $c))
  )

Errors in alias definitions are reported once, at the definition.

  $ wax check errors.wat
  Error: Unknown type: index '$missing' is not bound.
    ──➤  errors.wat:8:20
   6 │   (@type $c1 (@type $c2))
   7 │   (@type $c2 (@type $c1))
   8 │   (@type $bad (ref $missing))
     ·                    ^^^^^^^^
   9 │   (func (param (@type $nope)) (param (@type $c1)))
  10 │   (func (param (@type $bad)) (param (@type $bad))))
  Error: The type alias '$c1' is defined in terms of itself.
   ──➤  errors.wat:6:10
  4 │   (@type $a i64)
  5 │   (@type $t i32)
  6 │   (@type $c1 (@type $c2))
    ·          ^^^
  7 │   (@type $c2 (@type $c1))
  8 │   (@type $bad (ref $missing))
  Error: The type alias '$c2' is defined in terms of itself.
   ──➤  errors.wat:7:10
  5 │   (@type $t i32)
  6 │   (@type $c1 (@type $c2))
  7 │   (@type $c2 (@type $c1))
    ·          ^^^
  8 │   (@type $bad (ref $missing))
  9 │   (func (param (@type $nope)) (param (@type $c1)))
  Error: The type alias '$a' is already defined.
   ──➤  errors.wat:4:10
  1 │ (module
  2 │   (type $t (struct))
  3 │   (@type $a i32)
    ·          ^^ previously defined here
  4 │   (@type $a i64)
    ·          ^^
  5 │   (@type $t i32)
  6 │   (@type $c1 (@type $c2))
  Error: The type alias '$t' has the name of a type definition.
   ──➤  errors.wat:5:10
  1 │ (module
  2 │   (type $t (struct))
    ·         ^^ type defined here
  3 │   (@type $a i32)
  4 │   (@type $a i64)
  5 │   (@type $t i32)
    ·          ^^
  6 │   (@type $c1 (@type $c2))
  7 │   (@type $c2 (@type $c1))
  Error: Unknown type alias '$nope'.
    ──➤  errors.wat:9:23
   7 │   (@type $c2 (@type $c1))
   8 │   (@type $bad (ref $missing))
   9 │   (func (param (@type $nope)) (param (@type $c1)))
     ·                       ^^^^^
  10 │   (func (param (@type $bad)) (param (@type $bad))))
  11 │ 
  [128]
  $ wax check errors.wax
  Error: A type alias named 'a' is already bound.
   ──➤  errors.wax:3:6
  1 │ type t = {};
  2 │ type a = i32;
    ·      ^ previously bound here
  3 │ type a = i64;
    ·      ^
  4 │ type t = i32;
  5 │ type c1 = c2;
  Error: A type named 't' is already bound.
   ──➤  errors.wax:4:6
  1 │ type t = {};
    ·      ^ previously bound here
  2 │ type a = i32;
  3 │ type a = i64;
  4 │ type t = i32;
    ·      ^
  5 │ type c1 = c2;
  6 │ type c2 = c1;
  Error: 'i32' is a reserved built-in type name.
    ──➤  errors.wax:8:6
   6 │ type c2 = c1;
   7 │ type bad = &missing;
   8 │ type i32 = i64;
     ·      ^^^
   9 │ fn f(x: nope, y: c1, z: t) {}
  10 │ fn g(x: bad, y: bad) {}
  Error: The type 'missing' is not bound.
   ──➤  errors.wax:7:13
  5 │ type c1 = c2;
  6 │ type c2 = c1;
  7 │ type bad = &missing;
    ·             ^^^^^^^
  8 │ type i32 = i64;
  9 │ fn f(x: nope, y: c1, z: t) {}
  Error: The type alias 'c1' is defined in terms of itself.
   ──➤  errors.wax:5:6
  3 │ type a = i64;
  4 │ type t = i32;
  5 │ type c1 = c2;
    ·      ^^
  6 │ type c2 = c1;
  7 │ type bad = &missing;
  Error: The type alias 'c2' is defined in terms of itself.
   ──➤  errors.wax:6:6
  4 │ type t = i32;
  5 │ type c1 = c2;
  6 │ type c2 = c1;
    ·      ^^
  7 │ type bad = &missing;
  8 │ type i32 = i64;
  Error: 'nope' is not a value type or a type alias.
    ──➤  errors.wax:9:9
   7 │ type bad = &missing;
   8 │ type i32 = i64;
   9 │ fn f(x: nope, y: c1, z: t) {}
     ·         ^^^^
  10 │ fn g(x: bad, y: bad) {}
  11 │ 
  [128]

An alias names a value type, so it is written alone, never where a type is
expected: after '&' or as a supertype.

  $ wax check as-type.wax
  Error:
    'n' is a type alias, which names a value type, where a type is expected.
   ──➤  as-type.wax:2:9
  1 │ type n = &?any;
  2 │ type t: n = { };
    ·         ^
  3 │ #[export]
  4 │ fn g(x: &n) {}
  Hint:
    An alias is written where a value type is expected, as 'n' alone, without
    '&'.
  Error:
    'n' is a type alias, which names a value type, where a type is expected.
   ──➤  as-type.wax:4:10
  2 │ type t: n = { };
  3 │ #[export]
  4 │ fn g(x: &n) {}
    ·          ^
  5 │ 
  Hint:
    An alias is written where a value type is expected, as 'n' alone, without
    '&'.
  [128]
  $ wax check as-type.wat
  Error: The type alias '$n' names a value type, where a type is expected.
   ──➤  as-type.wat:3:17
  1 │ (module
  2 │   (@type $n (ref null any))
  3 │   (type $t (sub $n (struct)))
    ·                 ^^
  4 │   (func (export "g") (param $x (ref $n))))
  5 │ 
  Hint: An alias is written where a value type is expected, as '(@type $n)'.
  Error: The type alias '$n' names a value type, where a type is expected.
   ──➤  as-type.wat:4:37
  2 │   (@type $n (ref null any))
  3 │   (type $t (sub $n (struct)))
  4 │   (func (export "g") (param $x (ref $n))))
    ·                                     ^^
  5 │ 
  Hint: An alias is written where a value type is expected, as '(@type $n)'.
  [128]

Type definitions and aliases share the 'type' keyword, but only a type
definition may have a supertype or sit in a rec group.

  $ wax check supertype.wax
  Error:
    Expecting 'describes', 'descriptor', 'open', or a composite type (a type
    with a supertype is a struct, array or function type; a type alias has
    none).
   ──➤  supertype.wax:2:13
  1 │ type s = open { f: i32 };
  2 │ type t: s = i64;
    ·             ^^^
  3 │ 
  [128]
  $ wax check rec.wax
  Error:
    Expecting 'describes', 'descriptor', 'open', or a composite type (a rec
    group holds struct, array and function types; a type alias goes outside it).
   ──➤  rec.wax:2:14
  1 │ rec {
  2 │     type n = i64;
    ·              ^^^
  3 │     type s = { f: n };
  4 │ }
  [128]

Discarding a cast to an alias is reported as discarding the cast to the type it
stands for, on both sides.

  $ wax check -W unused-result=warning discard.wax 2>&1 | grep Warning
  Warning [unused-result]:
  Warning [unused-result]:
  $ wax -f wat discard.wax -o discard.wat
  $ wax check -W unused-result=warning discard.wat 2>&1 | grep Warning
  Warning [unused-result]:
  Warning [unused-result]:

An alias may not take the name of a built-in type, a packed storage type or a
conversion target included: an alias [i8] would read back as the packed [i8].
A WAT alias with such a name is renamed on its way to Wax.

  $ wax check reserved.wax
  Error: 'i8' is a reserved built-in type name.
   ──➤  reserved.wax:1:6
  1 │ type i8 = i32;
    ·      ^^
  2 │ type i32_s = i64;
  3 │ 
  Error: 'i32_s' is a reserved built-in type name.
   ──➤  reserved.wax:2:6
  1 │ type i8 = i32;
  2 │ type i32_s = i64;
    ·      ^^^^^
  3 │ 
  [128]
  $ wax -f wax reserved.wat | tee reserved-rt.wax
  type i8_2 = i32;
  type s = { f: mut i8_2 };
  #[export]
  fn mk(x: i32) -> &s {
      { f: x };
  }
  $ wax -f wat reserved-rt.wax
  (@type $i8_2 i32)
  (type $s (struct (field $f (mut (@type $i8_2)))))
  (func $mk (export "mk") (param $x i32) (result (ref $s))
    (struct.new $s (local.get $x))
  )

An alias nothing reachable uses is reported, as an unused type is: one used
only by a function that never runs, or by a type nothing uses, is unused too.
The analysis is the same on both sides.

  $ wax check -W unused-field=warning unused.wax
  Warning [unused-field]: The type alias 'unused' is never used.
   ──➤  unused.wax:1:6
  1 │ type unused = i64;
    ·      ^^^^^^
  2 │ type _quiet = i64;
  3 │ type in_dead = i64;
  Warning [unused-field]: The type alias 'in_dead' is never used.
   ──➤  unused.wax:3:6
  1 │ type unused = i64;
  2 │ type _quiet = i64;
  3 │ type in_dead = i64;
    ·      ^^^^^^^
  4 │ type in_dead_type = i64;
  5 │ type via_chain = i32;
  Warning [unused-field]: The type alias 'in_dead_type' is never used.
   ──➤  unused.wax:4:6
  2 │ type _quiet = i64;
  3 │ type in_dead = i64;
  4 │ type in_dead_type = i64;
    ·      ^^^^^^^^^^^^
  5 │ type via_chain = i32;
  6 │ type chain = via_chain;
  Warning [unused-field]: The type 'dead_s' is never used.
    ──➤  unused.wax:8:6
   6 │ type chain = via_chain;
   7 │ type in_live = i64;
   8 │ type dead_s = { f: in_dead_type };
     ·      ^^^^^^
   9 │ fn dead(x: in_dead) {}
  10 │ #[export = "live"]
  Warning [unused-field]: The function 'dead' is never used.
    ──➤  unused.wax:9:4
   7 │ type in_live = i64;
   8 │ type dead_s = { f: in_dead_type };
   9 │ fn dead(x: in_dead) {}
     ·    ^^^^
  10 │ #[export = "live"]
  11 │ fn live(x: in_live, y: chain) {}
  $ wax -f wat unused.wax -o unused.wat
  $ wax check -W unused-field=warning unused.wat
  Warning [unused-field]: The function '$dead' is never used.
    ──➤  unused.wat:9:7
   7 │ (@type $in_live i64)
   8 │ (type $dead_s (struct (field $f (@type $in_dead_type))))
   9 │ (func $dead (param $x (@type $in_dead)))
     ·       ^^^^^
  10 │ (func $live (export "live")
  11 │   (param $x (@type $in_live)) (param $y (@type $chain))
  Warning [unused-field]: The type '$dead_s' is never used.
    ──➤  unused.wat:8:1
   6 │ (@type $chain (@type $via_chain))
   7 │ (@type $in_live i64)
   8 │ (type $dead_s (struct (field $f (@type $in_dead_type))))
     · ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   9 │ (func $dead (param $x (@type $in_dead)))
  10 │ (func $live (export "live")
  Warning [unused-field]: The type alias '$unused' is never used.
   ──➤  unused.wat:1:8
  1 │ (@type $unused i64)
    ·        ^^^^^^^
  2 │ (@type $_quiet i64)
  3 │ (@type $in_dead i64)
  Warning [unused-field]: The type alias '$in_dead' is never used.
   ──➤  unused.wat:3:8
  1 │ (@type $unused i64)
  2 │ (@type $_quiet i64)
  3 │ (@type $in_dead i64)
    ·        ^^^^^^^^
  4 │ (@type $in_dead_type i64)
  5 │ (@type $via_chain i32)
  Warning [unused-field]: The type alias '$in_dead_type' is never used.
   ──➤  unused.wat:4:8
  2 │ (@type $_quiet i64)
  3 │ (@type $in_dead i64)
  4 │ (@type $in_dead_type i64)
    ·        ^^^^^^^^^^^^^
  5 │ (@type $via_chain i32)
  6 │ (@type $chain (@type $via_chain))

An alias is expanded where it is used: one used in a type defined before the
type it names is an error there.

  $ wax check forward.wat
  Error: Unknown type: index '$t' is not bound.
   ──➤  forward.wat:3:34
  1 │ (module
  2 │   (@type $r (ref null $t))
    ·                       ^^ in the type alias definition
  3 │   (type $s (struct (field (@type $r))))
    ·                                  ^^
  4 │   (type $t (struct))
  5 │   (func (export "f") (param (@type $r))))
  [128]
  $ wax check forward.wax
  Error: The type 't' is not bound.
   ──➤  forward.wax:2:15
  1 │ type r = &?t;
    ·            ^ in the type alias definition
  2 │ type s = { f: r };
    ·               ^
  3 │ type t = {};
  4 │ #[export = "f"]
  Error: 't' is not a value type or a type alias.
   ──➤  forward.wax:5:15
  3 │ type t = {};
  4 │ #[export = "f"]
  5 │ fn f(x: r, y: t) {}
    ·               ^
  6 │ 
  Hint: A reference to type 't' is written '&t'.
  [128]

A value read from a declaration written with an alias has the alias's type,
so a local, a global or a block result inferred from it is declared with the
alias, and has the right type in every configuration.

  $ wax -f wat inferred.wax
  (@if $portable_int
    (@then (@type $nativeint i64))
    (@else (@type $nativeint i32))
  )
  (import "nativeint" "Nativeint_val"
    (func $Nativeint_val (param $v (ref eq)) (result (@type $nativeint)))
  )
  (import "nativeint" "caml_copy_nativeint"
    (func $caml_copy_nativeint (param $n (@type $nativeint)) (result (ref eq)))
  )
  (import "nativeint" "zero" (global $zero (@type $nativeint)))
  (type $cell (struct (field $v (mut (@type $nativeint)))))
  (type $digits (array (mut (@type $nativeint))))
  (global $z (@type $nativeint) (global.get $zero))
  (func $copy (export "copy") (param $v (ref eq)) (result (ref eq))
    (local $n (@type $nativeint))
    (local.set $n (call $Nativeint_val (local.get $v)))
    (return (call $caml_copy_nativeint (local.get $n)))
  )
  (func $field (export "field")
    (param $c (ref $cell)) (param $d (ref $digits)) (result (ref eq))
    (local $x (@type $nativeint)) (local $y (@type $nativeint))
    (local $b (@type $nativeint))
    (local.set $x (struct.get $cell $v (local.get $c)))
    (local.set $y (array.get $digits (local.get $d) (i32.const 0)))
    (local.set $b (block (result (@type $nativeint)) (local.get $x)))
    (struct.set $cell $v (local.get $c) (local.get $y))
    (return (call $caml_copy_nativeint (local.get $b)))
  )

Two values of the same alias's type join at that type, in a conditional
expression or at a block's exits. A select of an alias's type lowers to a
select of that type, and a cast to an alias of a value of that type is the
identity, which lowers to nothing.

  $ wax -f wat joins.wax
  (@if $p
    (@then (@type $n i64) (@type $r externref))
    (@else (@type $n i32) (@type $r anyref))
  )
  (import "m" "get" (func $get (result (@type $n))))
  (import "m" "getr" (func $getr (result (@type $r))))
  (func $f (export "f")
    (param $c i32) (param $a (@type $n)) (param $b (@type $n))
    (param $x (@type $r))
    (local $s (@type $n)) (local $t (@type $n)) (local $w (@type $n))
    (local $v (@type $r)) (local $z (@type $r))
    (local.set $s
      (select (result (@type $n)) (local.get $a) (local.get $b) (local.get $c)))
    (local.set $t
      (if (result (@type $n)) (local.get $c)
        (then (local.get $a))
        (else (local.get $b))))
    (local.set $w
      (block $l (result (@type $n))
        (if (local.get $c) (then (br $l (local.get $a))))
        (local.get $b)))
    (local.set $v (local.get $x))
    (local.set $z
      (select (result (@type $r)) (local.get $x) (call $getr) (local.get $c)))
  )

The locals of a multi-value binding, and the result of a block operand left
unwritten, take the aliases of the types they are inferred from too.

  $ wax -f wat operands.wax
  (@if $p (@then (@type $n i64)) (@else (@type $n i32)))
  (type $ft (func (param (@type $n))))
  (type $k (cont $ft))
  (import "m" "two" (func $two (result (@type $n) (@type $n))))
  (func $f (export "f") (param $c (ref $k)) (param $a (@type $n))
    (local $y (@type $n)) (local $x (@type $n))
    (call $two)
    (local.set $y)
    (local.set $x)
    (resume $k (block (result (@type $n)) (local.get $a)) (local.get $c))
  )

A block left unwritten in a function body takes the alias of the function's
declared result, as it does in each configuration.

  $ wax -f wat body.wax
  (@if $p (@then (@type $r (ref extern))) (@else (@type $r externref)))
  (func $f (export "f") (param $x (ref extern)) (result (@type $r))
    (block (result (@type $r)) (local.get $x))
  )
  $ wax -D p=false -f wat body.wax
  (@type $r externref)
  (func $f (export "f") (param $x (ref extern)) (result (@type $r))
    (block (result (@type $r)) (local.get $x))
  )

So does one passed as an operand: a call argument, a struct field or an array
element declared with an alias.

  $ wax -f wat slots.wax
  (@if $p (@then (@type $r (ref extern))) (@else (@type $r externref)))
  (type $s (struct (field $f (mut (@type $r)))))
  (type $a (array (mut (@type $r))))
  (type $ft (func (param (@type $r)) (result (@type $r))))
  (table $tb 1 (ref null $ft))
  (func $h (type $ft) (param $x (@type $r)) (result (@type $r)) (local.get $x))
  (func $f (export "f")
    (param $x (ref extern)) (param $c i32) (param $fr (ref $ft))
    (param $sr (ref $s)) (param $ar (ref $a)) (result (@type $r))
    (drop (call $h (block (result (@type $r)) (local.get $x))))
    (drop
      (call_ref $ft (block (result (@type $r)) (local.get $x)) (local.get $fr)))
    (drop
      (call_indirect $tb (type $ft)
        (if (result (@type $r)) (local.get $c)
          (then (local.get $x))
          (else (local.get $x))) (i32.const 0)))
    (drop (struct.new $s (block (result (@type $r)) (local.get $x))))
    (struct.set $s $f (local.get $sr)
      (block (result (@type $r)) (local.get $x)))
    (drop
      (array.new $a (block (result (@type $r)) (local.get $x)) (i32.const 1)))
    (drop
      (array.new_fixed $a 2 (block (result (@type $r)) (local.get $x))
        (local.get $x)))
    (array.set $a (local.get $ar) (i32.const 0)
      (block (result (@type $r)) (local.get $x)))
    (return_call $h (block (result (@type $r)) (local.get $x)))
  )

And one holding a value a stack-switching instruction delivers: the results of
the continuation a resume runs, of the tag a suspend raises, or the parameters
of the continuation a switch switches to.

  $ wax -f wat switching.wax
  (@if $p
    (@then (@type $r externref) (@type $k (ref null $ct2)))
    (@else (@type $r (ref extern)) (@type $k (ref $ct2)))
  )
  (type $ft (func (result (@type $r))))
  (type $ct (cont $ft))
  (type $gt (func (result (@type $r))))
  (tag $e)
  (tag $ts (type $gt))
  (type $ft1 (func))
  (rec (type $ft2 (func (param (@type $k)))) (type $ct2 (cont $ft2)))
  (tag $t (type $ft1))
  (func $res (param $c (ref $ct))
    (drop (block (result (@type $r)) (resume $ct (local.get $c))))
  )
  (func $rthrow (param $c (ref $ct))
    (drop (block (result (@type $r)) (resume_throw $ct $e (local.get $c))))
  )
  (func $rref (param $c (ref $ct)) (param $x (ref exn))
    (drop
      (block (result (@type $r))
        (resume_throw_ref $ct (local.get $x) (local.get $c))))
  )
  (func $sus (drop (block (result (@type $r)) (suspend $ts))))
  (func $switch (type $ft2) (param $x (@type $k))
    (drop (block (result (@type $k)) (switch $ct2 $t (local.get $x))))
  )

The operands they take have the alias their parameters are declared with too:
a literal passed as one has the alias's type, which differs between
configurations, and converting unresolved says so.

  $ wax -f wat switching-bind.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  switching-bind.wax:3:31
  1 │ #[if(p)] { type n = i32; } #[else] { type n = i64; }
  2 │ type ft1 = fn(n); type ct1 = cont ft1; type ft0 = fn(); type ct0 = cont ft0;
  3 │ fn g(x: &ct1) { _ = ct0::bind(123, x); }
    ·                               ^^^
  4 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]
  $ wax -f wat switching-resume.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  switching-resume.wax:3:26
  1 │ #[if(p)] { type n = i32; } #[else] { type n = i64; }
  2 │ type ft1 = fn(n); type ct1 = cont ft1; type ft0 = fn(); type ct0 = cont ft0;
  3 │ fn g(x: &ct1) { x.resume(123); }
    ·                          ^^^
  4 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]
  $ wax -f wat switching-switch.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  switching-switch.wax:7:25
  5 │ type ca = cont fa;
  6 │ tag t: fb ;
  7 │ fn g(x: &ca) { x.switch(123, tag: t); }
    ·                         ^^^
  8 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]

A declared type written with an alias is still the type a function of the
same signature reuses: the global's type is [$t], not a new function type.

  $ wax -f wat reuse.wax
  (@type $word i32)
  (type $t (func (result (@type $word))))
  (func $get (result (@type $word)) (i32.const 42))
  (global $f (export "f") (ref $t) (ref.func $get))

An alias defined as a conditional one is conditional too, and a select whose
type is given by its context (a returned value) lowers like any other.

  $ wax -f wat chain.wax
  (@if $p (@then (@type $n i32)) (@else (@type $n eqref)))
  (@type $m (@type $n))
  (func $sel (export "sel")
    (param $a (@type $m)) (param $b (@type $m)) (param $c i32)
    (result (@type $m))
    (return
      (select (result (@type $m)) (local.get $a) (local.get $b) (local.get $c)))
  )
  (func $sel2 (export "sel2")
    (param $a (@type $n)) (param $b (@type $n)) (param $c i32)
    (result (@type $n))
    (return
      (select (result (@type $n)) (local.get $a) (local.get $b) (local.get $c)))
  )

A type is reused only where it is the same type in every configuration: a cast
to [&fn() -> i64] does not reuse a [fn() -> n] whose [n] is [i64] in one
configuration only, and a function's own type keeps the alias it is written
with.

  $ wax -f wat reuse-cast.wax
  (@if $p (@then (@type $n i64)) (@else (@type $n i32)))
  (type $t (func (result (@type $n))))
  (func $c (export "c") (param $x (ref func)) (result (ref func))
    (return (ref.cast (ref $"<fn:->I;>") (local.get $x)))
  )
  (func $h (export "h") (param $x (ref $t)) (result (ref $t))
    (return (local.get $x))
  )
  (type $"<fn:->I;>" (func (result i64)))
  $ wax -f wat reuse-func.wax
  (@if $p (@then (@type $word i64)) (@else (@type $word i32)))
  (func $get (result (@type $word))
    (@if $p (@then (return (i64.const 1))) (@else (return (i32.const 1))))
  )
  (global $f (export "f") (ref $<func:get>) (ref.func $get))
  (type $<func:get> (func (result (@type $word))))

An inline function type written with a conditional alias is a type of its own,
not the one the alias stands for in the configuration typed.

  $ wax -f wat inline-fn.wax
  (@if $p (@then (@type $word i64)) (@else (@type $word i32)))
  (func $c1 (export "c1") (param $x (ref func)) (result (ref func))
    (return (ref.cast (ref $"<fn:->@word;>") (local.get $x)))
  )
  (func $c2 (export "c2") (param $x (ref func)) (result (ref func))
    (return (ref.cast (ref $"<fn:->I;>") (local.get $x)))
  )
  (type $"<fn:->@word;>" (func (result (@type $word))))
  (type $"<fn:->I;>" (func (result i64)))

A struct inheriting its supertype's fields with [..] inherits them as written,
aliases included.

  $ wax -f wat splice.wax
  (@if $p (@then (@type $n i64)) (@else (@type $n i32)))
  (type $base (sub (struct (field $f (mut (@type $n))))))
  (type $sub
    (sub final $base (struct (field $f (mut (@type $n))) (field $g i32)))
  )
  (func $rd (export "rd") (param $s (ref $sub)) (result (@type $n))
    (local $y (@type $n))
    (local.set $y (struct.get $sub $f (local.get $s)))
    (return (local.get $y))
  )

A cast to a conditional alias is an instruction that depends on the
configuration ([ref.cast eqref] in one, [ref.cast anyref] in the other). Each
configuration is fine, but the module converted as a whole cannot hold it.

  $ wax check cast.wax
  $ wax -f wat cast.wax
  Error:
    This cast to the type alias 'n' has no single WebAssembly form: the alias
    stands for different types under a conditional annotation.
    ──➤  cast.wax:11:12
   9 │ #[export]
  10 │ fn c(x: &?any) -> n {
  11 │     return x as n;
     ·            ^^^^^^
  12 │ }
  13 │ 
  Hint:
    Cast in the branches of a conditional, or resolve the conditionals with -D.
  [128]
  $ wax -D p=false -f wat cast.wax
  (@type $n anyref)
  (func $c (export "c") (param $x anyref) (result (@type $n))
    (return (ref.cast anyref (local.get $x)))
  )

A number literal that takes its type from a conditional alias is an
[i64.const] in one configuration and an [i32.const] in the other.

  $ wax check literal.wax
  $ wax -f wat literal.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
    ──➤  literal.wax:11:16
   9 │ #[export]
  10 │ fn zero() -> n {
  11 │     let x: n = 0;
     ·                ^
  12 │     return x;
  13 │ }
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]
  $ wax -D p=false -f wat literal.wax
  (@type $n i32)
  (func $zero (export "zero") (result (@type $n))
    (local $x (@type $n))
    (local.set $x (i32.const 0))
    (return (local.get $x))
  )

When every branch defines the alias as the same type, the literal has one form.

  $ wax -f wat literal-same.wax
  (@if $p (@then (@type $n i32)) (@else (@type $n i32)))
  (func $zero (export "zero") (result (@type $n))
    (local $x (@type $n))
    (local.set $x (i32.const 0))
    (return (local.get $x))
  )

Each configuration is checked, not only the ones the conversion types: here
the literal is an f32 only when neither p nor q holds.

  $ wax -f wat literal-nested.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
    ──➤  literal-nested.wax:16:16
  14 │     #[else]
  15 │     {
  16 │         _: n = 2.5;
     ·                ^^^
  17 │     }
  18 │ }
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]

A null typed by a conditional alias is a null of the alias's type, which may
be in a different hierarchy in each configuration. A negative literal is
reported whole.

  $ wax -f wat null.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
    ──➤  null.wax:11:12
   9 │ #[export]
  10 │ fn f() {
  11 │     _: n = null;
     ·            ^^^^
  12 │ }
  13 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]
  $ wax -f wat negative.wax
  Error:
    This literal takes the type of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
    ──➤  negative.wax:11:12
   9 │ #[export]
  10 │ fn f() {
  11 │     _: n = -1;
     ·            ^^
  12 │ }
  13 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]

A cast that has one target wherever it occurs converts.

  $ wax -f wat cast-branches.wax
  (@if $p (@then (@type $n (ref eq))) (@else (@type $n (ref any))))
  (func $c (export "c") (param $x (ref any)) (result (@type $n))
    (@if $p
      (@then (return (ref.cast (ref eq) (local.get $x))))
      (@else (return (ref.cast (ref any) (local.get $x)))))
  )

A branching cast on a value of a conditional alias, the test of a match among
them, takes a source type that holds in every configuration: its source type
cannot be the alias, so it is a common supertype of what the alias stands for.

  $ wax check cast-source.wax
  $ wax -f wat cast-source.wax
  (@if $p
    (@then (@type $n (ref eq)) (@type $s (ref $sub)))
    (@else (@type $n eqref) (@type $s (ref null $base)))
  )
  (type $base (sub (struct (field $a i32))))
  (type $sub (sub $base (struct (field $a i32) (field $b i32))))
  (type $leaf
    (sub final $sub (struct (field $a i32) (field $b i32) (field $c i32)))
  )
  (func $m (export "m") (param $v (@type $n)) (result i32)
    (local $p (ref $base))
    (block $default
      (local.set $p
        (block $arm (result (ref $base))
          (drop (br_on_cast $arm eqref (ref $base) (local.get $v)))
          (br $default)))
      (return (struct.get $base $a (local.get $p))))
    (return (i32.const 0))
  )
  (func $hit (export "hit") (param $v (@type $s)) (result i32)
    (drop
      (block $l (result (ref $leaf))
        (br_on_cast $l (ref null $base) (ref $leaf) (local.get $v))
        (return (i32.const 0))))
    (return (i32.const 1))
  )
  (func $miss (export "miss") (param $v (@type $s)) (result i32)
    (drop
      (block $l (result (ref null $base))
        (br_on_cast_fail $l (ref null $base) (ref $leaf) (local.get $v))
        (return (i32.const 1))))
    (return (i32.const 0))
  )

That common source type also types what the cast leaves when it fails: the
value sent to the label of a br_on_cast_fail, or kept by a br_on_cast. It is
then wider than in some configuration, nullable here where the alias is &any.
Where that wider value does not fit where it goes, no source type holds in
every configuration, and the cast has no single form, though each
configuration compiles on its own.

  $ wax check cast-residual.wax
  $ wax -D p=false -f wasm cast-residual.wax -o /dev/null
  $ wax -f wat cast-residual.wax
  Error:
    This cast has no single WebAssembly form: the value it tests has different
    types under different conditional annotations, and what it leaves when the
    cast fails, typed from a source type that holds in all of them, does not fit
    where it goes in every one.
    ──➤  cast-residual.wax:12:27
  10 │ #[export]
  11 │ fn fails(x: a) -> a {
  12 │     return 'l: do a { _ = br_on_cast_fail 'l &t x; return x; };
     ·                           ^^^^^^^^^^^^^^^^^^^^^^^
  13 │ }
  14 │ 
  Hint:
    Cast in the branches of a conditional, or resolve the conditionals with -D.
  [128]
  $ wax check cast-fallthrough.wax
  $ wax -f wat cast-fallthrough.wax
  Error:
    This cast has no single WebAssembly form: the value it tests has different
    types under different conditional annotations, and what it leaves when the
    cast fails, typed from a source type that holds in all of them, does not fit
    where it goes in every one.
    ──➤  cast-fallthrough.wax:12:28
  10 │ #[export]
  11 │ fn falls(x: a) -> a {
  12 │     _ = 'l: do &t { return br_on_cast 'l &t x; };
     ·                            ^^^^^^^^^^^^^^^^^^
  13 │     return x;
  14 │ }
  Hint:
    Cast in the branches of a conditional, or resolve the conditionals with -D.
  [128]

Where it fits, the cast converts.

  $ wax -f wat cast-residual-fits.wax
  (@if $p (@then (@type $a anyref)) (@else (@type $a (ref any))))
  (type $t (struct))
  (func $fits (export "fits") (param $x (@type $a)) (result anyref)
    (return
      (block $l (result anyref)
        (drop (br_on_cast_fail $l anyref (ref $t) (local.get $x)))
        (return (local.get $x))))
  )

A branching cast on a descriptor, br_on_cast_desc_eq, takes a source type that
holds in every configuration too, whichever branch defines the narrower one,
and has no single form where what it leaves when the cast fails does not fit.

  $ wax -X custom-descriptors -f wat cast-desc-hit.wax
  (@if $p (@then (@type $a (ref any))) (@else (@type $a anyref)))
  (rec
    (type $obj (descriptor $obj_desc) (struct (field $x i32)))
    (type $obj_desc (describes $obj) (struct (field $info i32)))
  )
  (func $hit (export "hit")
    (param $v (@type $a)) (param $d (ref (exact $obj_desc))) (result i32)
    (drop
      (block $l (result (ref (exact $obj)))
        (drop
          (br_on_cast_desc_eq $l anyref (ref (exact $obj)) (local.get $v)
            (local.get $d)))
        (return (i32.const 0))))
    (return (i32.const 1))
  )
  $ wax -X custom-descriptors -f wat cast-desc-miss.wax
  Error:
    This cast has no single WebAssembly form: the value it tests has different
    types under different conditional annotations, and what it leaves when the
    cast fails, typed from a source type that holds in all of them, does not fit
    where it goes in every one.
    ──➤  cast-desc-miss.wax:8:27
   6 │ #[export]
   7 │ fn miss(v: a, d: &!obj_desc) -> a {
   8 │     return 'l: do a { _ = br_on_cast_fail 'l descriptor(d) v; return v; };
     ·                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   9 │ }
  10 │ 
  Hint:
    Cast in the branches of a conditional, or resolve the conditionals with -D.
  [128]

A field access on a value whose struct type differs between configurations
reads the field at the position it has in one of them. The struct types are
related by subtyping, and a subtype keeps its supertype's field names, so the
field is at the same position in all of them: field.wax, where s2 would move
s1's field f, is rejected where s2 is defined (see also cond-field-position.t).

  $ wax check field.wax
  Error:
    This field is the field 'f' of 's1', so it must keep that name: a field has
    one name in all the subtypes of a type.
   ──➤  field.wax:2:17
  1 │ type s1 = open { f: i32 };
    ·                  ^ The supertype names it here.
  2 │ type s2: s1 = { a: i32, f: i32 };
    ·                 ^
  3 │ #[if(p)]
  4 │ {
  Hint: Name it 'f', or write '..' to inherit the supertype's fields.
  [128]
  $ wax -f wat field-same.wax
  (type $s1 (sub (struct (field $f i32))))
  (type $s2 (sub final $s1 (struct (field $f i32) (field $g i32))))
  (@if $p (@then (@type $n (ref $s1))) (@else (@type $n (ref $s2))))
  (func $get (export "get") (param $x (@type $n)) (result i32)
    (return (struct.get $s1 $f (local.get $x)))
  )

Code whose lowering depends on the type an alias stands for, such as an
arithmetic operation, only lowers in a resolved configuration. Converting it
unresolved reports the operation, rather than a mismatch in the lowered module.

  $ wax check shared.wax
  $ wax -f wat shared.wax
  Error:
    This operation is on a value of the type alias 'nativeint' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  shared.wax:4:12
  2 │ #[export = "double"]
  3 │ fn double(x: nativeint) -> nativeint {
  4 │     return x + x;
    ·            ^^^^^
  5 │ }
  6 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -D portable_int=false -f wat shared.wax
  (@type $nativeint i32)
  (func $double (export "double")
    (param $x (@type $nativeint)) (result (@type $nativeint))
    (return (i32.add (local.get $x) (local.get $x)))
  )

So does any operation whose instruction its operands' types pick: a method on
a value, a store, a compound assignment, a conversion, a cast of a reference
whose instructions depend on whether it is an extern reference, a nullable
one, or an i31 one, when that differs between configurations. The operands
need not have an alias: a constant declared with a different type in each
branch is reported too, as is a literal passed to a function declared that
way. Written in the branches of a conditional, the same operation converts.

  $ wax -f wat op-method.wax
  Error:
    This operation is on a value of the type alias 'f' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-method.wax:2:26
  1 │ #[if(p)] { type n = i64; type f = f64; } #[else] { type n = i32; type f = f32; }
  2 │ fn g(x: f) -> f { return x.sqrt(); }
    ·                          ^^^^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-store.wax
  Error:
    This operation is on a value of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-store.wax:3:14
  1 │ #[if(p)] { type n = i64; type f = f64; } #[else] { type n = i32; type f = f32; }
  2 │ memory m: i32 [1];
  3 │ fn g(x: n) { m.store32(0, x); }
    ·              ^^^^^^^^^^^^^^^
  4 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-compound.wax
  Error:
    This operation is on a value of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-compound.wax:2:33
  1 │ #[if(p)] { type n = i64; type f = f64; } #[else] { type n = i32; type f = f32; }
  2 │ fn g(x: n) -> n { let y: n = x; y += x; return y; }
    ·                                 ^^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-convert.wax
  Error:
    This operation is on a value of the type alias 'n' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-convert.wax:2:28
  1 │ #[if(p)] { type n = i64; type f = f64; } #[else] { type n = i32; type f = f32; }
  2 │ fn g(x: n) -> f64 { return x as f64_s; }
    ·                            ^^^^^^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-hierarchy.wax
  Error:
    This operation is on a value of the type alias 'r' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-hierarchy.wax:3:29
  1 │ #[if(p)] { type r = &eq; } #[else] { type r = &extern; }
  2 │ type cell = { value: i32 };
  3 │ fn g(x: r) -> i32 { return (x as &cell).value; }
    ·                             ^^^^^^^^^^
  4 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-null-check.wax
  Error:
    This operation is on a value of the type alias 'r' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-null-check.wax:2:29
  1 │ #[if(p)] { type r = &extern; } #[else] { type r = &?extern; }
  2 │ fn g(x: r) -> &any { return x as &any; }
    ·                             ^^^^^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat op-i31.wax
  Error:
    This operation is on a value of the type alias 'r' and has no single
    WebAssembly form: the alias stands for different types under a conditional
    annotation.
   ──➤  op-i31.wax:2:28
  1 │ #[if(p)] { type r = &i31; } #[else] { type r = &eq; }
  2 │ fn g(x: r) -> i32 { return x as i32_s; }
    ·                            ^^^^^^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]

A null takes the hierarchy of the cast it meets, so a cast of either a struct
or a null converts.

  $ wax -f wat op-hierarchy-null.wax
  (type $s (struct))
  (func $f
    (struct.new_default $s)
    (ref.null none)
    (@if $p (@then (drop)))
    (drop (extern.convert_any))
    (unreachable)
  )
  $ wax -f wat op-unaliased.wax
  Error:
    This operation has no single WebAssembly form: its operands have different
    types under different conditional annotations.
   ──➤  op-unaliased.wax:2:14
  1 │ #[if(p)] { const g: i64 = 0; } #[else] { const g: i32 = 0; }
  2 │ fn f() { _ = g + g; }
    ·              ^^^^^
  3 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat literal-unaliased.wax
  Error:
    This literal has no single WebAssembly form: it takes different types under
    different conditional annotations.
   ──➤  literal-unaliased.wax:2:12
  1 │ #[if(p)] { fn k(x: i64) {} } #[else] { fn k(x: i32) {} }
  2 │ fn j() { k(5); }
    ·            ^
  3 │ 
  Hint:
    Write it in the branches of a conditional, give it a type of its own, or
    resolve the conditionals with -D.
  [128]

An inferred declaration has the type of what declares it: a non-null value of
a conditional alias has no alias, so a block or a local holding one has no
single form, while annotating it with the alias gives it one. Where the
declarations nest, the innermost is reported.

  $ wax -f wat decl-block.wax
  Error:
    The result type of this block is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-block.wax:2:22
  1 │ #[if(p)] { type r = &?extern; } #[else] { type r = &?eq; }
  2 │ fn f(x: r) 'l: { _ = do { br_on_null 'l x; }; }
    ·                      ^^^^^^^^^^^^^^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-local.wax
  Error:
    The type of the local 'y' is inferred as different types under different
    conditional annotations, so its declaration has no single WebAssembly form.
   ──➤  decl-local.wax:2:14
  1 │ #[if(p)] { type r = &?extern; } #[else] { type r = &?eq; }
  2 │ fn f(x: r) { let y = x!; let z: r = x!; }
    ·              ^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-nested.wax
  Error:
    The result type of this block is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-nested.wax:2:18
  1 │ #[if(p)] { fn k() -> i64 { 0; } } #[else] { fn k() -> i32 { 0; } }
  2 │ fn j() { let y = do { k(); }; }
    ·                  ^^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-annotated.wax
  (@if $p (@then (@type $r externref)) (@else (@type $r eqref)))
  (func $f (param $x (@type $r))
    (local $y (@type $r))
    (local.set $y (ref.as_non_null (local.get $x)))
    (drop (block (result (@type $r)) (br_on_null 1 (local.get $x))))
  )

The same holds for a global whose type is left unwritten, and for a selection
of references, whose instruction is typed with its result: ascribing it the
alias gives it one form.

  $ wax -f wat decl-global.wax
  Error:
    The type of the global 'g' is inferred as different types under different
    conditional annotations, so its declaration has no single WebAssembly form.
   ──➤  decl-global.wax:2:1
  1 │ #[if(p)] { const h: i64 = 0; } #[else] { const h: i32 = 0; }
  2 │ const g = h;
    · ^^^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-select.wax
  Error:
    The result type of this selection is inferred as different types under
    different conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-select.wax:2:32
  1 │ #[if(p)] { type r = &?extern; } #[else] { type r = &?eq; }
  2 │ fn f(x: r, y: r, c: i32) { _ = c ? x! : y!; }
    ·                                ^^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-select-ascribed.wax
  (@if $p (@then (@type $r externref)) (@else (@type $r eqref)))
  (func $f (param $x (@type $r)) (param $y (@type $r)) (param $c i32)
    (drop
      (select (result (@type $r)) (ref.as_non_null (local.get $x))
        (ref.as_non_null (local.get $y)) (local.get $c)))
  )

Where one of the types a declaration is inferred with is a supertype of the
others, it is declared with that one, whichever branch defines it.

  $ wax -f wat decl-supertype.wax
  (type $s1 (sub (struct (field $f i32))))
  (type $s2 (sub final $s1 (struct (field $f i32) (field $g i32))))
  (@if $p
    (@then
      (func $make (result (ref $s2))
        (return (struct.new $s2 (i32.const 1) (i32.const 2))))
      (global $h (ref $s2) (struct.new $s2 (i32.const 1) (i32.const 2))))
    (@else
      (func $make (result (ref $s1)) (return (struct.new $s1 (i32.const 1))))
      (global $h (ref $s1) (struct.new $s1 (i32.const 1))))
  )
  (global $g (ref $s1) (global.get $h))
  (func $get (param $c i32) (result i32)
    (local $y (ref $s1))
    (local.set $y (call $make))
    (drop (block (result (ref $s1)) (call $make)))
    (drop
      (select (result (ref $s1)) (call $make) (local.get $y) (local.get $c)))
    (struct.get $s1 $f (local.get $y))
  )

The supertype also types where the declared value goes, as the lowering
declares it: where a configuration needs the narrower type it infers there,
there is no single form, though each configuration compiles on its own.

  $ wax -f wat decl-narrow-local.wax
  Error:
    The type of the local 'y' is inferred as different types under different
    conditional annotations, so its declaration has no single WebAssembly form.
   ──➤  decl-narrow-local.wax:5:10
  3 │ #[if(p)] { fn make() -> &s2 { return {s2| f: 1, g: 2}; } fn use(x: &s2) {} }
  4 │ #[else] { fn make() -> &s1 { return {s1| f: 1}; } fn use(x: &s1) {} }
  5 │ fn f() { let y = make(); use(y); }
    ·          ^^^^^^^^^^^^^^
  6 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-narrow-block.wax
  Error:
    The result type of this block is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-narrow-block.wax:5:14
  3 │ #[if(p)] { fn make() -> &s2 { return {s2| f: 1, g: 2}; } fn use(x: &s2) {} }
  4 │ #[else] { fn make() -> &s1 { return {s1| f: 1}; } fn use(x: &s1) {} }
  5 │ fn f() { use(do { make(); }); }
    ·              ^^^^^^^^^^^^^^
  6 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-narrow-select.wax
  Error:
    The result type of this selection is inferred as different types under
    different conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-narrow-select.wax:5:20
  3 │ #[if(p)] { fn make() -> &s2 { return {s2| f: 1, g: 2}; } fn use(x: &s2) {} }
  4 │ #[else] { fn make() -> &s1 { return {s1| f: 1}; } fn use(x: &s1) {} }
  5 │ fn f(c: i32) { use(c ? make() : make()); }
    ·                    ^^^^^^^^^^^^^^^^^^^
  6 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-narrow-global.wax
  Error:
    The type of the global 'g' is inferred as different types under different
    conditional annotations, so its declaration has no single WebAssembly form.
   ──➤  decl-narrow-global.wax:5:1
  3 │ #[if(p)] { const h: &s2 = {s2| f: 1, g: 2}; fn use(x: &s2) {} }
  4 │ #[else] { const h: &s1 = {s1| f: 1}; fn use(x: &s1) {} }
  5 │ const g = h;
    · ^^^^^^^^^^^^
  6 │ fn f() { use(g); }
  7 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]

A function declared without a named type has a type named after it, which
stands for a different type in each configuration declaring the function with
a different signature: a declaration inferred from a reference to it has no
single form then, and one when the signatures agree, written the same, with a
conditional alias even.

  $ wax -f wat decl-func.wax
  Error:
    The result type of this block is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  decl-func.wax:2:18
  1 │ #[if(p)] { fn k() -> i64 { 0; } } #[else] { fn k() -> i32 { 0; } }
  2 │ fn j() { let y = do { k; }; }
    ·                  ^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-func-global.wax
  Error:
    The type of the global 'g' is inferred as different types under different
    conditional annotations, so its declaration has no single WebAssembly form.
   ──➤  decl-func-global.wax:2:1
  1 │ #[if(p)] { fn k() -> i64 { 0; } } #[else] { fn k() -> i32 { 0; } }
  2 │ let g = k;
    · ^^^^^^^^^^
  3 │ 
  Hint:
    Give it a type that holds in every configuration (a type alias defined in
    the branches), write it in the branches of a conditional, or resolve the
    conditionals with -D.
  [128]
  $ wax -f wat decl-func-same.wax
  (@if $p
    (@then (func $k (result i32) (i32.const 1)))
    (@else (func $k (result i32) (i32.const 0)))
  )
  (func $j
    (local $f (ref $<func:k>))
    (local.set $f (ref.func $k))
    (drop (call_ref $<func:k> (local.get $f)))
  )
  (type $<func:k> (func (result i32)))
  $ wax -f wat decl-func-alias.wax
  (@if $p (@then (@type $w i64)) (@else (@type $w i32)))
  (func $k (param $x (@type $w)) (result (@type $w)) (local.get $x))
  (func $j (param $y (@type $w))
    (local $f (ref $<func:k>))
    (local.set $f (ref.func $k))
    (drop (call_ref $<func:k> (local.get $y) (local.get $f)))
  )
  (type $<func:k> (func (param $x (@type $w)) (result (@type $w))))

An access, a call through a reference or a construction names a type, taken
from its operand or its context. When that type differs between
configurations, the access names the one the others are subtypes of, which
it reads the same field of in each, whichever branch defines it; with no such
type, or for the other constructs, it has no single form.

  $ wax -f wat field-supertype.wax
  (type $s1 (sub (struct (field $f i32))))
  (type $s2 (sub final $s1 (struct (field $f i32) (field $g i32))))
  (@if $p (@then (@type $n (ref $s2))) (@else (@type $n (ref $s1))))
  (func $get (export "get") (param $x (@type $n)) (result i32)
    (return (struct.get $s1 $f (local.get $x)))
  )
  $ wax -f wat field-covariant.wax
  (type $s1 (sub (struct (field $f anyref))))
  (type $s2 (sub final $s1 (struct (field $f eqref))))
  (@if $p (@then (@type $n (ref $s1))) (@else (@type $n (ref $s2))))
  (func $get (param $x (@type $n)) (result anyref)
    (return (struct.get $s1 $f (local.get $x)))
  )
  $ wax -f wat imm-array.wax
  Error:
    This value has different types under different conditional annotations, none
    of them a supertype of the others, so an access to it has no single
    WebAssembly form.
   ──➤  imm-array.wax:4:18
  2 │ type b = [mut i64];
  3 │ #[if(p)] { type r = &a; } #[else] { type r = &b; }
  4 │ fn f(x: r) { _ = x[0]; }
    ·                  ^
  5 │ 
  Hint:
    Access it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat imm-call-ref.wax
  Error:
    This call has no single WebAssembly form: the function reference it calls
    has different types under different conditional annotations.
   ──➤  imm-call-ref.wax:4:18
  2 │ type u = fn() -> i64;
  3 │ #[if(p)] { type r = &?t; } #[else] { type r = &?u; }
  4 │ fn f(x: r) { _ = x!(); }
    ·                  ^^^^
  5 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat imm-construct.wax
  Error:
    The type of this value is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  imm-construct.wax:4:22
  2 │ type b = [mut i64];
  3 │ #[if(p)] { type r = &a; } #[else] { type r = &b; }
  4 │ fn f() -> r { return [0; 3]; }
    ·                      ^^^^^^
  5 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat imm-struct.wax
  Error:
    The type of this value is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  imm-struct.wax:4:23
  2 │ type s2 = { f: mut i32 };
  3 │ #[if(p)] { type n = &s1; } #[else] { type n = &s2; }
  4 │ fn mk() -> n { return {f: 1}; }
    ·                       ^^^^^^
  5 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat imm-string.wax
  Error:
    The type of this value is inferred as different types under different
    conditional annotations, so it has no single WebAssembly form.
   ──➤  imm-string.wax:4:23
  2 │ type b = [mut i16];
  3 │ #[if(p)] { type n = &a; } #[else] { type n = &b; }
  4 │ fn mk() -> n { return "ab"; }
    ·                       ^^^^
  5 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -f wat imm-cont.wax
  Error:
    This instruction has no single WebAssembly form: the value it applies to has
    different types under different conditional annotations.
   ──➤  imm-cont.wax:6:18
  4 │ type c2 = cont f2;
  5 │ #[if(p)] { type k = &c1; } #[else] { type k = &c2; }
  6 │ fn g(x: k) { _ = x.resume(); }
    ·                  ^^^^^^^^^^
  7 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]
  $ wax -X custom-descriptors -f wat imm-descriptor.wax
  Error:
    This instruction has no single WebAssembly form: the value it applies to has
    different types under different conditional annotations.
    ──➤  imm-descriptor.wax:10:18
   8 │ }
   9 │ #[if(p)] { type r = &o1; } #[else] { type r = &o2; }
  10 │ fn g(x: r) { _ = x.descriptor; }
     ·                  ^^^^^^^^^^^^
  11 │ 
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]

What such an access reads is typed by the supertype's field. Where a subtype
refines the field and a configuration needs the refined type, the access has
no single form.

  $ wax -f wat field-narrow.wax
  Error:
    This value has different types under different conditional annotations, so
    an access to it names the supertype that holds in all of them; what the
    access reads, typed from that supertype, does not fit where it goes in every
    one, so it has no single WebAssembly form.
   ──➤  field-narrow.wax:4:28
  2 │ type s2: s1 = { f: &?eq };
  3 │ #[if(p)] { type n = &s1; type r = &?any; } #[else] { type n = &s2; type r = &?eq; }
  4 │ fn get(x: n) -> r { return x.f; }
    ·                            ^
  5 │ 
  Hint:
    Access it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]

An operand taken off the stack of unreachable code picks no form: any
instruction accepts it. The comparison below compares the struct with such an
operand when dbg is set, and two of them otherwise, so it is a ref.eq in every
configuration.

  $ wax -f wat op-unreachable.wax
  (type $s (struct (field $f (mut i64))))
  (func $f
    (return)
    (struct.new_default $s)
    (@if $dbg (@then (i64.const 1)))
    (drop)
    (drop (ref.eq))
    (unreachable)
  )
A select between two such operands takes its type from its use: a number
when dbg is unset, a reference when it is set. An untyped select accepts them
in both.

  $ wax -f wat select-unreachable.wax
  (func $f
    (local $l64 i64)
    (return)
    (select)
    (@if $dbg (@then (i64.const 1)))
    (local.set $l64)
    (block (param externref) (drop))
    (unreachable)
  )
  $ wax -f wat op-branches.wax
  (@if $p
    (@then (@type $n i64) (@type $f f64))
    (@else (@type $n i32) (@type $f f32))
  )
  (func $g (param $x (@type $n)) (result (@type $n))
    (@if $p
      (@then (return (i64.add (local.get $x) (local.get $x))))
      (@else (return (i32.add (local.get $x) (local.get $x)))))
  )

Typing a value of an alias retypes no unrelated value: an operator joining
one with the result of a '!' used to give every later '!' in the module that
alias, in one configuration's run and not the other, so the block below had
no single form (fuzz finding):

  $ cat > shared-type.wax <<'WAX'
  > #[if(c)]
  > {
  >     type a = i32;
  > }
  > #[else]
  > {
  >     type a = i32;
  > }
  > fn h(x: &?any) {
  >     _ = do { !x };
  > }
  > fn f() -> a {
  >     unreachable;
  > }
  > fn k(y: &?any) -> i32 {
  >     f() | !y
  > }
  > WAX
  $ wax -f wat shared-type.wax
  (@if $c (@then (@type $a i32)) (@else (@type $a i32)))
  (func $h (param $x anyref)
    (drop (block (result i32) (ref.is_null (local.get $x))))
  )
  (func $f (result (@type $a)) (unreachable))
  (func $k (param $y anyref) (result i32)
    (i32.or (call $f) (ref.is_null (local.get $y)))
  )
