`a && b` and `a || b` compile to an `if`, with the constant branch `0` or `1`:

  $ wax -f wat ops.wax
  (func $p (param $x i32) (result i32) (local.get $x))
  (func $and (export "and") (param $x i32) (param $y i32) (result i32)
    (if (result i32) (local.get $x) (then (local.get $y)) (else (i32.const 0)))
  )
  (func $or (export "or") (param $x i32) (param $y i32) (result i32)
    (if (result i32) (local.get $x) (then (i32.const 1)) (else (local.get $y)))
  )
  (func $mixed (export "mixed")
    (param $x i32) (param $y i32) (param $z i32) (result i32)
    (if (result i32) (local.get $x)
      (then (i32.const 1))
      (else
        (if (result i32) (local.get $y)
          (then (local.get $z))
          (else (i32.const 0)))))
  )
  (func $grouped (export "grouped")
    (param $x i32) (param $y i32) (param $z i32) (result i32)
    (if (result i32)
      (if (result i32) (local.get $x)
        (then (i32.const 1))
        (else (local.get $y)))
      (then (local.get $z))
      (else (i32.const 0)))
  )
  (func $cond (export "cond") (param $x i32) (param $y i32) (result i32)
    (if (result i32)
      (if (result i32) (i32.gt_s (local.get $x) (i32.const 0))
        (then (i32.lt_s (call $p (local.get $y)) (i32.const 10)))
        (else (i32.const 0)))
      (then (i32.const 1))
      (else (i32.const 2)))
  )
  (func $count (export "count") (param $x i32) (param $y i32) (result i32)
    (local $n i32)
    (local.set $n (i32.const 0))
    (loop $loop
      (if (local.get $x)
        (then
          (if (local.get $y)
            (then
              (local.set $x (i32.sub (local.get $x) (i32.const 1)))
              (local.set $n (i32.add (local.get $n) (i32.const 1)))
              (br $loop))))))
    (local.get $n)
  )

The formatter keeps them, adding parentheses only where precedence needs them:

  $ wax format ops.wax
  fn p(x: i32) -> i32 {
      x;
  }
  #[export = "and"]
  fn and(x: i32, y: i32) -> i32 {
      x && y;
  }
  #[export = "or"]
  fn or(x: i32, y: i32) -> i32 {
      x || y;
  }
  #[export = "mixed"]
  fn mixed(x: i32, y: i32, z: i32) -> i32 {
      x || y && z;
  }
  #[export = "grouped"]
  fn grouped(x: i32, y: i32, z: i32) -> i32 {
      (x || y) && z;
  }
  #[export = "cond"]
  fn cond(x: i32, y: i32) -> i32 {
      if x >s 0 && p(y) <s 10 {
          1;
      } else {
          2;
      }
  }
  #[export = "count"]
  fn count(x: i32, y: i32) -> i32 {
      let n = 0;
      while x && y {
          x -= 1;
          n += 1;
      }
      n;
  }

Converting a module shows those two shapes of `if` as `&&` and `||`. An `if`
whose other branch is also a constant, or the branches the other way round, or
another result type, stays an `if`:

  $ wax -f wax shapes.wat
  fn f(x: i32) -> i32 {
      x;
  }
  #[export]
  fn and(x: i32, y: i32) -> i32 {
      x && f(y);
  }
  #[export]
  fn or(x: i32, y: i32) -> i32 {
      x || y;
  }
  #[export]
  fn consts(x: i32) -> i32 {
      if x {
          1;
      } else {
          0;
      }
  }
  #[export]
  fn swapped(x: i32, y: i32) -> i32 {
      if x {
          0;
      } else {
          y;
      }
  }
  #[export]
  fn wide(x: i32, y: i64) -> i64 {
      if x {
          y;
      } else {
          0;
      }
  }

A binary round trip gives back the same instructions:

  $ wax -f wasm shapes.wat -o shapes.wasm
  $ wax -f wax shapes.wasm -o shapes.wax
  $ wax -f wasm shapes.wax -o back.wasm
  $ wax -f wat shapes.wasm | grep -v '^(type' > orig.wat
  $ wax -f wat back.wasm | grep -v '^(type' > back.wat
  $ diff orig.wat back.wat

The operands are `i32` conditions:

  $ cat > bad.wax <<'WAX'
  > fn f(x: i64, y: i32) -> i32 { x && y }
  > fn g(x: i32, y: f32) -> i32 { x || y }
  > WAX
  $ wax check -W unused-field=hidden bad.wax
  Error: This expression has type 'i64' but is expected to have type 'i32'.
   ──➤  bad.wax:1:31
  1 │ fn f(x: i64, y: i32) -> i32 { x && y }
    ·                               ^
  2 │ fn g(x: i32, y: f32) -> i32 { x || y }
  3 │ 
  Error: This expression has type 'f32' but is expected to have type 'i32'.
   ──➤  bad.wax:2:36
  1 │ fn f(x: i64, y: i32) -> i32 { x && y }
  2 │ fn g(x: i32, y: f32) -> i32 { x || y }
    ·                                    ^
  3 │ 
  [128]

A tail call (`become`) is a statement, not an expression, so an `if` with a
`return_call` branch stays an `if` rather than becoming `&&` or `||`:

  $ cat > tail.wat <<'WAT'
  > (module
  >   (func $f (param $x i32) (result i32) (local.get $x))
  >   (func $tail_or (export "tail_or") (param $x i32) (param $y i32) (result i32)
  >     (if (result i32) (local.get $x) (then (i32.const 1)) (else (return_call $f (local.get $y)))))
  >   (func $tail_and (export "tail_and") (param $x i32) (param $y i32) (result i32)
  >     (if (result i32) (local.get $x) (then (return_call $f (local.get $y))) (else (i32.const 0)))))
  > WAT
  $ wax -f wax tail.wat -o tail.wax
  $ cat tail.wax
  fn f(x: i32) -> i32 {
      x;
  }
  #[export]
  fn tail_or(x: i32, y: i32) -> i32 {
      if x {
          1;
      } else {
          become f(y);
      }
  }
  #[export]
  fn tail_and(x: i32, y: i32) -> i32 {
      if x {
          become f(y);
      } else {
          0;
      }
  }
  $ wax -f wasm tail.wax -o tail.wasm
