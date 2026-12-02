A plain (unsigned) cast never crosses the int/float boundary: converting between
the families is an integer<->float [convert]/[trunc], which needs an explicit
signedness ([as f32_s], [as i32_u]), and a float<->float cast ([demote]/[promote])
has none. Typing accepted several such casts on a value that was still flexible —
a committed integer/float, or a polymorphic reference — and [to_wasm] then hit an
assertion having no instruction to emit. They are now clean type errors, matching
the rejection of the same cast on a concrete [i32]/[f32]. Regressions found by the
AST-mutation fuzzer.

A committed float cast to an integer with a plain cast (no signedness):

  $ echo 'fn f() { (1.0 + 2.0) as i32; }' > a.wax
  $ wax check a.wax
  Error: This value of type 'float' cannot be cast to the target type.
   ──➤  a.wax:1:11
  1 │ fn f() { (1.0 + 2.0) as i32; }
    ·           ^^^^^^^^^
  2 │ 
  Hint:
    Write 'as i32_s' for a signed result, or 'as i32_u' for an unsigned one.
    Both saturate when the float is out of range; to trap instead, call
    'trunc_i32_s()' or 'trunc_i32_u()'.
  [128]

A committed integer cast to a float with a plain cast:

  $ echo 'fn f() { (5 & 3) as f32; }' > b.wax
  $ wax check b.wax
  Error: This value of type 'int' cannot be cast to the target type.
   ──➤  b.wax:1:11
  1 │ fn f() { (5 & 3) as f32; }
    ·           ^^^^^
  2 │ 
  Hint:
    Write 'as f32_s' if the integer is signed, or 'as f32_u' if it is unsigned.
  [128]

A signedness on a float-to-float cast is meaningless:

  $ echo 'fn f(x: f64) -> f32 { x as f32_u; }' > c.wax
  $ wax check c.wax
  Error: This value of type 'f64' cannot be cast to the target type.
   ──➤  c.wax:1:23
  1 │ fn f(x: f64) -> f32 { x as f32_u; }
    ·                       ^
  2 │ 
  [128]

A polymorphic reference (here [null!] in dead code) cannot convert to a float:

  $ printf 'fn f() -> f32 {\n    unreachable;\n    null! as f32_u;\n}\n' > d.wax
  $ wax check d.wax
  Error: This value of type '&_' cannot be cast to the target type.
   ──➤  d.wax:3:5
  1 │ fn f() -> f32 {
  2 │     unreachable;
  3 │     null! as f32_u;
    ·     ^^^^^
  4 │ }
  5 │ 
  [128]

The signed forms, a float->float plain cast, and a numeric literal folded to the
other family all still compile.

  $ printf 'fn f(x: f64, y: i32) -> i32 {\n    (x as f32 as i32_s) + (y as f32_s as i32_s) + (5 as f32 as i32_s);\n}\n' > ok.wax
  $ wax check ok.wax

A widening to i64 of an i32, or to i32 of a packed field, also needs a
signedness, and the hint names it. Through an alias, the hint names the type the
alias stands for (#16):

  $ cat > widen.wax <<'WAX'
  > type s = { b: i8 };
  > type real = f64;
  > fn f(s: &s, x: i32) { _ = x as i64; _ = s.b as i32; _ = x as real; }
  > WAX
  $ wax check widen.wax
  Error: This value of type 'i32' cannot be cast to the target type.
   ──➤  widen.wax:3:27
  1 │ type s = { b: i8 };
  2 │ type real = f64;
  3 │ fn f(s: &s, x: i32) { _ = x as i64; _ = s.b as i32; _ = x as real; }
    ·                           ^
  4 │ 
  Hint: Write 'as i64_s' to sign-extend, or 'as i64_u' to zero-extend.
  Error: This value of type 'i8' cannot be cast to the target type.
   ──➤  widen.wax:3:41
  1 │ type s = { b: i8 };
  2 │ type real = f64;
  3 │ fn f(s: &s, x: i32) { _ = x as i64; _ = s.b as i32; _ = x as real; }
    ·                                         ^^^
  4 │ 
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error: This value of type 'i32' cannot be cast to the target type.
   ──➤  widen.wax:3:57
  1 │ type s = { b: i8 };
  2 │ type real = f64;
  3 │ fn f(s: &s, x: i32) { _ = x as i64; _ = s.b as i32; _ = x as real; }
    ·                                                         ^
  4 │ 
  Hint:
    Write 'as f64_s' if the integer is signed, or 'as f64_u' if it is unsigned.
  [128]

An atomic narrow load only zero-extends, so its hint names the unsigned form
alone:

  $ cat > atomic.wax <<'WAX'
  > memory m: i32 [1, 1] shared;
  > fn f(p: i32) { _ = m.atomic_load8(p) as i32; }
  > WAX
  $ wax check atomic.wax 2>&1 | grep '^Hint'
  Hint: An atomic load only zero-extends: write 'as i32_u'.
