A 'dispatch' bracket can be keyed: each entry names the index it maps, as an
integer literal or a constant, an immutable 'i32' global whose initializer the
compiler can evaluate. The table runs from 0 to the largest key, and an index
no key names goes to the 'else' label. The keys may come in any order, and
several may map to the same label:

  $ wax tags.wax -f wat -v
  (global $TAG_STRING i32 (i32.const 0))
  (global $TAG_BOOL i32 (i32.add (global.get $TAG_STRING) (i32.const 1)))
  (global $TAG_NUMBER i32 (i32.const 3))
  
  (func $kind (export "kind") (param $t i32) (result i32)
    (block $bad
      (block $number
        (block $bool
          (block $string
            (br_table $string $bool $bad $number $bad $number $bad
              (local.get $t)))
          (return (i32.const 10)))
        (return (i32.const 20)))
      (return (i32.const 30)))
    (return (i32.const -1))
  )

Formatting keeps the keys as written:

  $ wax tags.wax -f wax
  const TAG_STRING = 0;
  const TAG_BOOL: i32 = TAG_STRING + 1;
  const TAG_NUMBER = 3;
  
  #[export = "kind"]
  fn kind(t: i32) -> i32 {
      dispatch t [
          TAG_STRING -> 'string, TAG_BOOL -> 'bool, TAG_NUMBER -> 'number, 0x5 -> 'number, else 'bad
      ] {
          'string: {
              return 10;
          }
          'bool: {
              return 20;
          }
          'number: {
              return 30;
          }
          'bad: {
              return -1;
          }
      }
  }

The constants are not in the binary, so decompiling cannot give them back.
As most of this table does not go to the default, it comes back positional:

  $ wax tags.wax -f wat | wax -i wat -f wax
  const TAG_STRING = 0;
  const TAG_BOOL = TAG_STRING + 1;
  const TAG_NUMBER = 3;
  
  #[export]
  fn kind(t: i32) -> i32 {
      dispatch t [ 'string, 'bool, 'bad, 'number, 'bad, 'number, else 'bad ] {
          'string: {
              return 10;
          }
          'bool: {
              return 20;
          }
          'number: {
              return 30;
          }
          'bad: {
              return -1;
          }
      }
  }

A key must be a constant, at most 65535, and different from the other keys:

  $ wax check errors.wax
  Error: The global 'counter' is mutable, so it cannot be a key.
    ──➤  errors.wax:12:9
  10 │ fn f(x: i32, n: i32) {
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
     ·         ^^^^^^^
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
  14 │     ] {
  Hint:
    A key is an integer literal or a 'const' i32 global defined in this module,
    whose initializer is a literal, another such global, or a sum, difference or
    product of them.
  Error: The global 'wide' is not an i32, so it cannot be a key.
    ──➤  errors.wax:12:24
  10 │ fn f(x: i32, n: i32) {
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
     ·                        ^^^^
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
  14 │     ] {
  Hint:
    A key is an integer literal or a 'const' i32 global defined in this module,
    whose initializer is a literal, another such global, or a sum, difference or
    product of them.
  Error:
    The value of the global 'base' is not known at compile time, so it cannot be
    a key.
    ──➤  errors.wax:12:36
  10 │ fn f(x: i32, n: i32) {
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
     ·                                    ^^^^
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
  14 │     ] {
  Hint:
    A key is an integer literal or a 'const' i32 global defined in this module,
    whose initializer is a literal, another such global, or a sum, difference or
    product of them.
  Error:
    The value of the global 'derived' is not known at compile time, so it cannot
    be a key.
    ──➤  errors.wax:12:48
  10 │ fn f(x: i32, n: i32) {
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
     ·                                                ^^^^^^^
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
  14 │     ] {
  Hint:
    A key is an integer literal or a 'const' i32 global defined in this module,
    whose initializer is a literal, another such global, or a sum, difference or
    product of them.
  Error: The name 'n' is a local, not a constant, so it cannot be a key.
    ──➤  errors.wax:12:63
  10 │ fn f(x: i32, n: i32) {
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
     ·                                                               ^
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
  14 │     ] {
  Hint:
    A key is an integer literal or a 'const' i32 global defined in this module,
    whose initializer is a literal, another such global, or a sum, difference or
    product of them.
  Error: The global 'nope' is not bound.
    ──➤  errors.wax:13:9
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
     ·         ^^^^
  14 │     ] {
  15 │         'a: {}
  Error: This key is 70000, but a key must be between 0 and 65535.
    ──➤  errors.wax:13:21
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
     ·                     ^^^^^
  14 │     ] {
  15 │         'a: {}
  Hint:
    A key is an index into the jump table, which has an entry for every index up
    to the largest key.
  Error: This key is -1, but a key must be between 0 and 65535.
    ──➤  errors.wax:13:34
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
     ·                                  ^^^^^
  14 │     ] {
  15 │         'a: {}
  Hint:
    A key is an index into the jump table, which has an entry for every index up
    to the largest key.
  Error: This key is 2, the value of an earlier key.
    ──➤  errors.wax:13:56
  11 │     dispatch x [
  12 │         counter -> 'a, wide -> 'a, base -> 'a, derived -> 'a, n -> 'a,
  13 │         nope -> 'a, 70000 -> 'a, minus -> 'a, A -> 'a, B -> 'b, else 'b
     ·                                                        ^
     ·                                               ^ other key here
  14 │     ] {
  15 │         'a: {}
  [128]

Keyed and positional entries do not mix:

  $ cat > mixed.wax <<'WAX'
  > fn f(x: i32) {
  >     dispatch x ['a, 1 -> 'b, else 'b] { 'a: {} 'b: {} }
  > }
  > WAX
  $ wax mixed.wax -f wat
  Error: Expecting case labels.
   ──➤  mixed.wax:2:21
  1 │ fn f(x: i32) {
  2 │     dispatch x ['a, 1 -> 'b, else 'b] { 'a: {} 'b: {} }
    ·                     ^
  3 │ }
  4 │ 
  [128]

A constant defined in the branches of a conditional may have a different value
in each configuration. Each one has a jump table of its own, so checking accepts
the module, and so does converting it for one configuration:

  $ wax check conditional.wax
  $ wax conditional.wax -f wat -D wasi | grep br_table
        (block $a (br_table $c $a $b $c (local.get $x)))

But converting the module as one for every configuration is rejected, as no
single table holds in all of them:

  $ wax conditional.wax -f wat
  Error:
    The keys of this 'dispatch' have different values under different
    conditional annotations, so its jump table has no single WebAssembly form.
    ──➤  conditional.wax:11:17
   9 │ #[export = "f"]
  10 │ fn f(x: i32) -> i32 {
  11 │     dispatch x [TAG_A -> 'a, TAG_B -> 'b, else 'c] {
     ·                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  12 │         'a: { return 1; }
  13 │         'b: { return 2; }
  Hint:
    Write it in the branches of a conditional, or resolve the conditionals with
    -D.
  [128]

A constant with the same value in every configuration is fine:

  $ wax same.wax -f wat | grep br_table
      (block $a (br_table $b $b $b $a $b (local.get $x)))

A keyed dispatch in a branch of a conditional is resolved in the
configurations that select that branch, so each branch gets its own table:

  $ wax in_branch.wax -f wat | grep -E 'br_table|@if|@else'
    (@if $wasi
          (block $a (br_table $b $a $b (local.get $x)))
      (@else
          (block $a (br_table $a $b (local.get $x)))

Constants initialized with unary '+', an ascription, or a character literal
also evaluate for keys:

  $ cat > const_forms.wax <<'WAX'
  > const A = +1;
  > const B = (2 : i32);
  > const C = '\x04';
  > #[export = "f"]
  > fn f(x: i32) {
  >     dispatch x [A -> 'a, B -> 'b, C -> 'c, else 'd] { 'a: {} 'b: {} 'c: {} 'd: {} }
  > }
  > WAX
  $ wax const_forms.wax -f wat | grep br_table
        (block $b (block $a (br_table $d $a $b $d $c $d (local.get $x))))))

A 'br_table' bracket can be keyed too:

  $ wax br_table.wax -f wat | grep br_table
        (block $a (br_table $a $d $d $d $b $d (local.get $x)))
  $ wax br_table.wax -f wax | grep br_table
                  br_table [ 0 -> 'a, K -> 'b, else 'd ] x;

Labels on invalid or duplicate keys are still checked (and marked used):

  $ cat > bad_key_labels.wax <<'WAX'
  > #[export = "f"]
  > fn f(x: i32) {
  >     'c: do {
  >         'b: do {
  >             'a: do {
  >                 br_table [70000 -> 'missing, 0 -> 'a, 0 -> 'b, else 'c] x;
  >             }
  >         }
  >     }
  > }
  > WAX
  $ wax check bad_key_labels.wax
  Error: This key is 70000, but a key must be between 0 and 65535.
   ──➤  bad_key_labels.wax:6:27
  4 │         'b: do {
  5 │             'a: do {
  6 │                 br_table [70000 -> 'missing, 0 -> 'a, 0 -> 'b, else 'c] x;
    ·                           ^^^^^
  7 │             }
  8 │         }
  Hint:
    A key is an index into the jump table, which has an entry for every index up
    to the largest key.
  Error: This key is 0, the value of an earlier key.
   ──➤  bad_key_labels.wax:6:55
  4 │         'b: do {
  5 │             'a: do {
  6 │                 br_table [70000 -> 'missing, 0 -> 'a, 0 -> 'b, else 'c] x;
    ·                                                       ^
    ·                                              ^ other key here
  7 │             }
  8 │         }
  Error: The label 'missing' is not bound.
   ──➤  bad_key_labels.wax:6:36
  4 │         'b: do {
  5 │             'a: do {
  6 │                 br_table [70000 -> 'missing, 0 -> 'a, 0 -> 'b, else 'c] x;
    ·                                    ^^^^^^^^
  7 │             }
  8 │         }
  [128]

Converting from WebAssembly writes a table keyed by integer literals when most
of its entries go to the default, and positional otherwise: when they do not,
or when the last entry goes to the default, which the keyed form would leave
out, shortening the table:

  $ wax sparse.wat -f wax | grep -E 'dispatch|br_table'
      dispatch x [ 0 -> 'a, 4 -> 'b, 7 -> 'b, else 'd ] {
      dispatch x [ 'a, 'd, 'd, 'd, else 'd ] {
      dispatch x [ 'a, 'd, 'b, else 'd ] {
                  br_table [ 0 -> 'a, 4 -> 'a, else 'd ] (7, x);

Either way, the Wax converts back to the same tables:

  $ grep -o 'br_table[^(]*' sparse.wat
  br_table $a $d $d $d $b $d $d $b $d 
  br_table $a $d $d $d $d 
  br_table $a $d $b $d 
  br_table $a $d $d $d $a $d 
  $ wax sparse.wat -f wax | wax -i wax -f wat | grep -o 'br_table[^(]*'
  br_table $a $d $d $d $b $d $d $b $d 
  br_table $a $d $d $d $d 
  br_table $a $d $b $d 
  br_table $a $d $d $d $a $d 

A sparse WebAssembly table whose last index exceeds 65535 stays positional so
that decompiled Wax still compiles back to the same table:

  $ awk 'BEGIN { printf "(module (func (export \"f\") (param $x i32) (block $d (block $a (br_table "; for (i=0; i<65536; i++) printf "$d "; print "$a $d (local.get $x))))))" }' > huge.wat
  $ wax huge.wat -f wax > huge.wax
  $ grep -c -- "->" huge.wax || true
  0
  $ wax huge.wax -f wat > /dev/null
