With no `else`, `if a && b { e }` compiles to `if a { if b { e } }`: the
second test runs only when the first passes, and no `0`/`1` value is built
in between. A label names the inner `if`. With an `else`, a branch hint, or
as a value, `&&` keeps its value form:

  $ wax -f wat nested.wax
  (func $chain (export "chain")
    (param $x i32) (param $y i32) (param $z i32) (result i32)
    (local $r i32)
    (local.set $r (i32.const 0))
    (if (i32.lt_s (local.get $x) (i32.const 1))
      (then
        (if (i32.ne (local.get $y) (i32.const 0))
          (then (local.set $r (i32.const 1))))))
    (if (local.get $x)
      (then
        (if (local.get $y)
          (then
            (if (local.get $z)
              (then (local.set $r (i32.add (local.get $r) (i32.const 2)))))))))
    (if (local.get $x)
      (then
        (if (local.get $y)
          (then
            (if (local.get $z)
              (then (local.set $r (i32.add (local.get $r) (i32.const 4)))))))))
    (if (local.get $x)
      (then
        (if
          (if (result i32) (local.get $y)
            (then (i32.const 1))
            (else (local.get $z)))
          (then (local.set $r (i32.add (local.get $r) (i32.const 8)))))))
    (local.get $r)
  )
  (func $labelled (export "labelled")
    (param $x i32) (param $y i32) (param $z i32) (result i32)
    (local $r i32)
    (local.set $r (i32.const 0))
    (if (local.get $x)
      (then
        (if $l (local.get $y)
          (then
            (if (local.get $z) (then (br $l)))
            (local.set $r (i32.const 1))))))
    (local.get $r)
  )
  (func $value_form (export "value_form")
    (param $x i32) (param $y i32) (result i32)
    (local $r i32)
    (local.set $r (i32.const 0))
    (if
      (if (result i32) (local.get $x)
        (then (local.get $y))
        (else (i32.const 0)))
      (then (local.set $r (i32.const 1)))
      (else (local.set $r (i32.const 2))))
    (@metadata.code.branch_hint "\01")
    (if
      (if (result i32) (local.get $x)
        (then (local.get $y))
        (else (i32.const 0)))
      (then (local.set $r (i32.add (local.get $r) (i32.const 4)))))
    (local.set $r
      (i32.add (local.get $r)
        (if (result i32) (local.get $x)
          (then (local.get $y))
          (else (i32.const 0)))))
    (local.get $r)
  )
  (func $spin (export "spin") (param $x i32) (param $y i32) (result i32)
    (loop $loop
      (if (local.get $x)
        (then
          (if (local.get $y)
            (then
              (local.set $x (i32.sub (local.get $x) (i32.const 1)))
              (br $loop))))))
    (local.get $x)
  )

Converting back shows the nested `if`s as `&&`, a chain without parentheses:

  $ wax -f wat nested.wax -o nested.wat
  $ wax -f wax nested.wat
  #[export]
  fn chain(x: i32, y: i32, z: i32) -> i32 {
      let r = 0;
      if x <s 1 && y != 0 {
          r = 1;
      }
      if x && y && z {
          r += 2;
      }
      if x && y && z {
          r += 4;
      }
      if x && (y || z) {
          r += 8;
      }
      r;
  }
  #[export]
  fn labelled(x: i32, y: i32, z: i32) -> i32 {
      let r = 0;
      'l: if x && y {
          if z {
              br 'l;
          }
          r = 1;
      }
      r;
  }
  #[export]
  fn value_form(x: i32, y: i32) -> i32 {
      let r = 0;
      if x && y {
          r = 1;
      } else {
          r = 2;
      }
      #[likely]
      if x && y {
          r += 4;
      }
      r += x && y;
      r;
  }
  #[export]
  fn spin(x: i32, y: i32) -> i32 {
      while x && y {
          x -= 1;
      }
      x;
  }

Other shapes stay nested. A value `&&` in the condition of an `if` with no
`else` shows as the `if` it is, since `&&` there would compile to the nested
form:

  $ wax -f wax shapes.wat
  #[export]
  fn f(x: i32, y: i32, z: i32) -> i32 {
      let r: i32;
      // a value && as the condition of an if with no else
      if
          if x => i32 {
              y;
          } else {
              0;
          } {
          r = 1;
      }
      // nested, the inner condition a value &&
      if
          x
              && if y {
                     z;
                 } else {
                     0;
                 } {
          r = 2;
      }
      // the outer label targeted
      'o: if x {
          if y {
              br_if 'o z;
              r = 3;
          }
      }
      // the inner if with an else
      if x {
          if y {
              r = 4;
          } else {
              r = 5;
          }
      }
      // the inner if hinted
      if x {
          #[unlikely]
          if y {
              r = 6;
          }
      }
      // a constant condition
      if 1 {
          if y {
              r = 7;
          }
      }
      r;
  }

A binary round trip gives back the same instructions:

  $ for f in nested.wax shapes.wat; do
  >   wax -f wasm $f -o a.wasm
  >   wax -f wax a.wasm -o a.wax
  >   wax -f wasm a.wax -o b.wasm
  >   wax -f wat a.wasm | grep -v '^(type' > a.wat
  >   wax -f wat b.wasm | grep -v '^(type' > b.wat
  >   diff a.wat b.wat
  > done

Each right operand of `&&` is then the condition of an `if`, so a constant
one is reported, in Wax as in the Wasm it compiles to:

  $ wax check -W constant-condition=warning lints.wax
  Warning [constant-condition]: This condition is always true.
   ──➤  lints.wax:2:13
  1 │ fn h(x: i32, y: i32) {
  2 │     if x && 1 { nop; }
    ·             ^
  3 │     if x && (y && 0) { nop; }
  4 │     while x && 1 { x -= 1; }
  Warning [constant-condition]: This condition is always false.
   ──➤  lints.wax:3:19
  1 │ fn h(x: i32, y: i32) {
  2 │     if x && 1 { nop; }
  3 │     if x && (y && 0) { nop; }
    ·                   ^
  4 │     while x && 1 { x -= 1; }
  5 │     if x && 1 { nop; } else { nop; }
  Warning [constant-condition]: This condition is always true.
   ──➤  lints.wax:4:16
  2 │     if x && 1 { nop; }
  3 │     if x && (y && 0) { nop; }
  4 │     while x && 1 { x -= 1; }
    ·                ^
  5 │     if x && 1 { nop; } else { nop; }
  6 │ }
  $ wax -f wat lints.wax -o lints.wat
  $ wax check -W constant-condition=warning lints.wat
  Warning [constant-condition]: This condition is always true.
   ──➤  lints.wat:2:29
  1 │ (func $h (param $x i32) (param $y i32)
  2 │   (if (local.get $x) (then (if (i32.const 1) (then (nop)))))
    ·                             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  3 │   (if (local.get $x)
  4 │     (then (if (local.get $y) (then (if (i32.const 0) (then (nop)))))))
  Warning [constant-condition]: This condition is always false.
   ──➤  lints.wat:4:37
  2 │   (if (local.get $x) (then (if (i32.const 1) (then (nop)))))
  3 │   (if (local.get $x)
  4 │     (then (if (local.get $y) (then (if (i32.const 0) (then (nop)))))))
    ·                                     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  5 │   (loop $loop
  6 │     (if (local.get $x)
  Warning [constant-condition]: This condition is always true.
    ──➤  lints.wat:8:10
   6 │     (if (local.get $x)
   7 │       (then
   8 │         (if (i32.const 1)
     · ╭────────^
   9 │           (then
     · │
  10 │             (local.set $x (i32.sub (local.get $x) (i32.const 1)))
     · │
  11 │             (br $loop))))))
     · ╰─────────────────────^
  12 │   (if
  13 │     (if (result i32) (local.get $x) (then (i32.const 1)) (else (i32.const 0)))
