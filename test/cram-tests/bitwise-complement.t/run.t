`~x` is the bitwise complement of an integer. It compiles to `x ^ -1`, with the
constant as the second operand:

  $ wax -f wat not.wax
  (func $a (export "a") (param $x i32) (result i32)
    (i32.xor (local.get $x) (i32.const -1))
  )
  (func $b (export "b") (param $x i64) (result i64)
    (i64.xor (local.get $x) (i64.const -1))
  )
  (func $c (export "c") (param $x i32) (param $y i32) (result i32)
    (i32.and (local.get $x)
      (i32.xor (i32.add (local.get $y) (i32.const 1)) (i32.const -1)))
  )
  (func $d (export "d") (param $x i32) (result i64)
    (i64.extend_i32_s (i32.xor (local.get $x) (i32.const -1)))
  )

Converting a module shows an `xor` with `-1` as its second operand as `~x`,
however the constant is spelled. A `-1` as the first operand stays `-1 ^ x`, as
`~x` would compile to the operands in the other order, and so does a constant
that is not all ones at the operation's width:

  $ wax -f wax xor.wat
  #[export]
  fn right(x: i32) -> i32 {
      ~x;
  }
  #[export]
  fn hex(x: i64) -> i64 {
      ~x;
  }
  #[export]
  fn left(x: i32) -> i32 {
      -1 ^ x;
  }
  #[export]
  fn low(x: i64) -> i64 {
      x ^ 0xffffffff;
  }
  #[export]
  fn dead() -> i32 {
      unreachable;
      !(~_ : i64);
  }

A binary round trip gives back the same instructions:

  $ wax -f wasm xor.wat -o xor.wasm
  $ wax -f wax xor.wasm -o xor.wax
  $ wax -f wasm xor.wax -o back.wasm
  $ wax -f wat xor.wasm | grep -v '^(type' > orig.wat
  $ wax -f wat back.wasm | grep -v '^(type' > back.wat
  $ diff orig.wat back.wat

`~` takes an integer and is not a constant expression. `~0` is `0 ^ -1`, an
operation with no effect, reported like the same `xor` in a module:

  $ wax check -W redundant=warning bad.wax
  Error: Only constant expressions are allowed here.
   ──➤  bad.wax:1:16
  1 │ const g: i32 = ~1;
    ·                ^^
  2 │ fn f(x: f64) -> f64 { ~x }
  3 │ #[export = "z"]
  Error: This expression has type 'f64' but is expected to have type 'int'.
   ──➤  bad.wax:2:24
  1 │ const g: i32 = ~1;
  2 │ fn f(x: f64) -> f64 { ~x }
    ·                        ^
  3 │ #[export = "z"]
  4 │ fn z() -> i32 { ~0 }
  Warning [redundant-operation]: This operation has no effect on its result.
   ──➤  bad.wax:4:17
  2 │ fn f(x: f64) -> f64 { ~x }
  3 │ #[export = "z"]
  4 │ fn z() -> i32 { ~0 }
    ·                 ^
  5 │ 
  [128]
