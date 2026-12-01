Regression (wasm-smith fuzzer, reduced): a block-like statement whose value is
left on the stack must keep a result type through `simplify`, or nothing in
statement position re-supplies it on a re-parse and the value is stranded
("This value remains on the stack"). Here the module casts the block's value
with `ref.cast anyref`. Converting keeps a cast of the module's own even when
the types make it redundant, so the cast states the type and the module
recompiles:

  $ cat > b.wat <<'WAT'
  > (module
  >   (type $t (struct))
  >   (func (export "f")
  >     block (result anyref)
  >       ref.null $t
  >     end
  >     ref.cast anyref
  >     ref.null eq
  >     drop
  >     drop))
  > WAT
  $ wax -i wat -f wax b.wat
  type t = { };
  #[export]
  fn f() {
      (do {
           (null : &?t);
       } as &?any);
      _ = (null : &?eq);
      _ = _;
  }
  $ wax -i wat -f wax b.wat -o b.wax && wax -i wax -f wasm b.wax -o /dev/null --validate
  Warning [upcast]:
    This cast always succeeds, since the value already has this type or a
    subtype of it, yet it still runs a check.
   ──➤  b.wax:4:6
  2 │ #[export]
  3 │ fn f() {
  4 │     (do {
    · ╭────^
  5 │          (null : &?t);
    · │
  6 │      } as &?any);
    · ╰─────────────^
  7 │     _ = (null : &?eq);
  8 │     _ = _;
  Hint:
    Write an ascription '(e : t)' instead, which states the type without a
    check, or remove the cast if the type is not needed.

The same holds where the leftover is the block's own trailing value.

  $ cat > t.wat <<'WAT'
  > (module
  >   (type $t (struct))
  >   (func (export "f") (result anyref)
  >     block (result anyref)
  >       ref.null $t
  >     end
  >     ref.cast anyref))
  > WAT
  $ wax -i wat -f wax t.wat
  type t = { };
  #[export]
  fn f() -> &?any {
      (do {
           (null : &?t);
       } as &?any);
  }
  $ wax -i wat -f wax t.wat -o t.wax && wax -i wax -f wasm t.wax -o /dev/null --validate
  Warning [upcast]:
    This cast always succeeds, since the value already has this type or a
    subtype of it, yet it still runs a check.
   ──➤  t.wax:4:6
  2 │ #[export]
  3 │ fn f() -> &?any {
  4 │     (do {
    · ╭────^
  5 │          (null : &?t);
    · │
  6 │      } as &?any);
    · ╰─────────────^
  7 │ }
  8 │ 
  Hint:
    Write an ascription '(e : t)' instead, which states the type without a
    check, or remove the cast if the type is not needed.

`if`, `loop` and `try` carry the same result annotation and reach the same
shape, so each keeps its own:

  $ cat > o.wat <<'WAT'
  > (module
  >   (type $t (struct))
  >   (tag $e)
  >   (func (export "i") (param $c i32)
  >     local.get $c
  >     if (result anyref)
  >       ref.null $t
  >     else
  >       ref.null $t
  >     end
  >     ref.cast anyref
  >     ref.null eq
  >     drop
  >     drop)
  >   (func (export "l")
  >     loop (result anyref)
  >       ref.null $t
  >     end
  >     ref.cast anyref
  >     ref.null eq
  >     drop
  >     drop)
  >   (func (export "t")
  >     try_table (result anyref) (catch_all 0)
  >       ref.null $t
  >     end
  >     ref.cast anyref
  >     ref.null eq
  >     drop
  >     drop))
  > WAT
  $ wax -i wat -f wax o.wat -o o.wax && cat o.wax
  type t = { };
  tag e();
  #[export]
  fn i(c: i32) {
      (if c {
           (null : &?t);
       } else {
           (null : &?t);
       } as &?any);
      _ = (null : &?eq);
      _ = _;
  }
  #[export]
  fn l() {
      (loop {
           (null : &?t);
       } as &?any);
      _ = (null : &?eq);
      _ = _;
  }
  #[export]
  fn t() 'l: {
      (try {
           (null : &?t);
       } catch [ _ -> 'l] as &?any);
      _ = (null : &?eq);
      _ = _;
  }
  $ wax -i wax -f wasm o.wax -o /dev/null --validate
  Warning [upcast]:
    This cast always succeeds, since the value already has this type or a
    subtype of it, yet it still runs a check.
    ──➤  o.wax:5:6
   3 │ #[export]
   4 │ fn i(c: i32) {
   5 │     (if c {
     · ╭────^
   6 │          (null : &?t);
     · │
   7 │      } else {
     · │
   8 │          (null : &?t);
     · │
   9 │      } as &?any);
     · ╰─────────────^
  10 │     _ = (null : &?eq);
  11 │     _ = _;
  Hint:
    Write an ascription '(e : t)' instead, which states the type without a
    check, or remove the cast if the type is not needed.
  Warning [upcast]:
    This cast always succeeds, since the value already has this type or a
    subtype of it, yet it still runs a check.
    ──➤  o.wax:15:6
  13 │ #[export]
  14 │ fn l() {
  15 │     (loop {
     · ╭────^
  16 │          (null : &?t);
     · │
  17 │      } as &?any);
     · ╰─────────────^
  18 │     _ = (null : &?eq);
  19 │     _ = _;
  Hint:
    Write an ascription '(e : t)' instead, which states the type without a
    check, or remove the cast if the type is not needed.
  Warning [upcast]:
    This cast always succeeds, since the value already has this type or a
    subtype of it, yet it still runs a check.
    ──➤  o.wax:23:6
  21 │ #[export]
  22 │ fn t() 'l: {
  23 │     (try {
     · ╭────^
  24 │          (null : &?t);
     · │
  25 │      } catch [ _ -> 'l] as &?any);
     · ╰──────────────────────────────^
  26 │     _ = (null : &?eq);
  27 │     _ = _;
  Hint:
    Write an ascription '(e : t)' instead, which states the type without a
    check, or remove the cast if the type is not needed.
