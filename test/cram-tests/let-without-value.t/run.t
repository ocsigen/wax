A local declared without an initial value takes its type's zero value, so it
needs a type. Without one it used to pass `wax check`, be silently left
unbound, and crash the conversion; it is now reported where it is declared,
and its uses do not report it again:

  $ cat > untyped.wax <<'WAX'
  > fn f() -> i32 {
  >     let v;
  >     v = 1;
  >     v + 1
  > }
  > WAX
  $ wax check untyped.wax
  Error: The local variable 'v' has neither a type nor an initial value.
   ──➤  untyped.wax:2:9
  1 │ fn f() -> i32 {
  2 │     let v;
    ·         ^
  3 │     v = 1;
  4 │     v + 1
  Hint: Give it a type, as in 'let v: i32;', or an initial value.
  [128]

A `_` binding with no initializer has nothing to discard, typed or not, alone
or in a tuple:

  $ cat > discard.wax <<'WAX'
  > fn f() {
  >     let _;
  >     let _: i32;
  >     let (a, _);
  > }
  > WAX
  $ wax check discard.wax
  Error: There is no value here for '_' to discard.
   ──➤  discard.wax:2:5
  1 │ fn f() {
  2 │     let _;
    ·     ^^^^^
  3 │     let _: i32;
  4 │     let (a, _);
  Error: There is no value here for '_' to discard.
   ──➤  discard.wax:3:5
  1 │ fn f() {
  2 │     let _;
  3 │     let _: i32;
    ·     ^^^^^^^^^^
  4 │     let (a, _);
  5 │ }
  Error: The local variable 'a' has neither a type nor an initial value.
   ──➤  discard.wax:4:10
  2 │     let _;
  3 │     let _: i32;
  4 │     let (a, _);
    ·          ^
  5 │ }
  6 │ 
  Hint: Give it a type, as in 'let a: i32;', or an initial value.
  Error: There is no value here for '_' to discard.
   ──➤  discard.wax:4:5
  2 │     let _;
  3 │     let _: i32;
  4 │     let (a, _);
    ·     ^^^^^^^^^^
  5 │ }
  6 │ 
  [128]

A typed local needs no initial value:

  $ cat > typed.wax <<'WAX'
  > fn f() -> i32 {
  >     let v: i32;
  >     v + 1
  > }
  > WAX
  $ wax check typed.wax
