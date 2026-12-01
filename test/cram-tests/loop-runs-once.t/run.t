A `loop` that nothing branches back to runs once. For a labelled loop this
replaces the unused-label warning; a label starting with `_` silences both.
A branch from dead code or a `br_table` counts:

  $ cat > loops.wax <<'WAX'
  > fn poll() -> i32 { 1 }
  > #[export]
  > fn a() { let n = 0; loop { n += poll(); } }
  > #[export]
  > fn b() { let n = 0; 'l: loop { n += poll(); } }
  > #[export]
  > fn c() { let n = 0; '_l: loop { n += poll(); } }
  > #[export]
  > fn d() { let n = 0; 'l: loop { n += poll(); br_if 'l n <u 10; } }
  > #[export]
  > fn e() { 'l: loop { return; br 'l; } }
  > #[export]
  > fn g() { 'o: do { 'l: loop { br_table ['l, else 'o] poll(); } } }
  > WAX
  $ wax check -W loop-runs-once=warning -W dead-code=hidden loops.wax
  Warning [loop-runs-once]:
    This loop runs only once: nothing branches back to its start.
   ──➤  loops.wax:3:21
  1 │ fn poll() -> i32 { 1 }
  2 │ #[export]
  3 │ fn a() { let n = 0; loop { n += poll(); } }
    ·                     ^^^^
  4 │ #[export]
  5 │ fn b() { let n = 0; 'l: loop { n += poll(); } }
  Hint:
    To repeat it, give it a label and branch to that label from the body. For a
    block that runs once, write 'do'.
  Warning [loop-runs-once]:
    This loop runs only once: nothing branches back to its start.
   ──➤  loops.wax:5:21
  3 │ fn a() { let n = 0; loop { n += poll(); } }
  4 │ #[export]
  5 │ fn b() { let n = 0; 'l: loop { n += poll(); } }
    ·                     ^^
  6 │ #[export]
  7 │ fn c() { let n = 0; '_l: loop { n += poll(); } }
  Hint:
    To repeat it, branch to its label from the body. For a block that runs once,
    write 'do'.

The Wasm validator reports the same loops, a numeric `br 0` counting as a
branch to the loop:

  $ cat > loops.wat <<'WAT'
  > (module
  >   (func $poll (result i32) (i32.const 1))
  >   (func (export "a") (loop (drop (call $poll))))
  >   (func (export "b") (loop $l (drop (call $poll))))
  >   (func (export "c") (loop $_l (drop (call $poll))))
  >   (func (export "d") (loop $l (br_if $l (call $poll))))
  >   (func (export "n") (loop (br_if 0 (call $poll)))))
  > WAT
  $ wax check -W loop-runs-once=warning loops.wat
  Warning [loop-runs-once]:
    This loop runs only once: nothing branches back to its start.
   ──➤  loops.wat:3:23
  1 │ (module
  2 │   (func $poll (result i32) (i32.const 1))
  3 │   (func (export "a") (loop (drop (call $poll))))
    ·                       ^
  4 │   (func (export "b") (loop $l (drop (call $poll))))
  5 │   (func (export "c") (loop $_l (drop (call $poll))))
  Hint:
    To repeat it, branch to it from the body. For a block that runs once, use
    'block'.
  Warning [loop-runs-once]:
    This loop runs only once: nothing branches back to its start.
   ──➤  loops.wat:4:28
  2 │   (func $poll (result i32) (i32.const 1))
  3 │   (func (export "a") (loop (drop (call $poll))))
  4 │   (func (export "b") (loop $l (drop (call $poll))))
    ·                            ^^
  5 │   (func (export "c") (loop $_l (drop (call $poll))))
  6 │   (func (export "d") (loop $l (br_if $l (call $poll))))
  Hint:
    To repeat it, branch to it from the body. For a block that runs once, use
    'block'.
