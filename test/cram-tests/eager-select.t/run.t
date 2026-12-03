The `eager-select` lint (in the `correctness` group). A Wax `?:` compiles to a
Wasm `select`, which evaluates *both* branches — so a trapping or effectful
operation in a branch runs even when the condition selects the other branch,
unlike the lazy `?:` of most languages.

On Wax source, the type checker flags each hazardous branch and points at the
`?:`. Pure branches (`x + 1`) are silent; a hazard buried under a pure operator
(`1 + (2 /s x)`) is still found; a nested `?:` is linted in its own right (the
inner division here, not the outer arm):

  $ wax check -W eager-select=warning eager.wax
  Warning [eager-select]:
    This operation is evaluated even when the condition selects the other
    branch.
   ──➤  eager.wax:4:37
  2 │ 
  3 │ #[export = "div"]
  4 │ fn div(c: i32, x: i32) -> i32 { c ? 1 /s x : 0; }
    ·                                     ^^^^^^
    ·                                 ^^^^^^^^^^^^^^ This '?:' evaluates both branches (it compiles to a 'select').
  5 │ 
  6 │ #[export = "call"]
  Hint: Use an 'if' expression to evaluate only the chosen branch.
  Warning [eager-select]:
    This operation is evaluated even when the condition selects the other
    branch.
   ──➤  eager.wax:7:30
  5 │ 
  6 │ #[export = "call"]
  7 │ fn call(c: i32) -> i32 { c ? f() : 0; }
    ·                              ^^^
    ·                          ^^^^^^^^^^^ This '?:' evaluates both branches (it compiles to a 'select').
  8 │ 
  9 │ #[export = "pure"]
  Hint: Use an 'if' expression to evaluate only the chosen branch.
  Warning [eager-select]:
    This operation is evaluated even when the condition selects the other
    branch.
    ──➤  eager.wax:13:45
  11 │ 
  12 │ #[export = "buried"]
  13 │ fn buried(c: i32, x: i32) -> i32 { c ? 1 + (2 /s x) : 0; }
     ·                                             ^^^^^^
     ·                                    ^^^^^^^^^^^^^^^^^^^^ This '?:' evaluates both branches (it compiles to a 'select').
  14 │ 
  15 │ #[export = "nested"]
  Hint: Use an 'if' expression to evaluate only the chosen branch.
  Warning [eager-select]:
    This operation is evaluated even when the condition selects the other
    branch.
    ──➤  eager.wax:16:53
  14 │ 
  15 │ #[export = "nested"]
  16 │ fn nested(c: i32, a: i32, x: i32) -> i32 { c ? (a ? 1 /s x : 0) : 7; }
     ·                                                     ^^^^^^
     ·                                                 ^^^^^^^^^^^^^^ This '?:' evaluates both branches (it compiles to a 'select').
  17 │ 
  Hint: Use an 'if' expression to evaluate only the chosen branch.

On WAT the Wasm validator mirrors it for a folded `select` (each value operand
is a distinct subtree). An unfolded `select` leaves its operands on the flat
instruction stream, out of the checker's reach, so it is not flagged:

  $ wax check -W eager-select=warning eager.wat
  Warning [eager-select]:
    This operation is evaluated even when the condition selects the other
    operand.
   ──➤  eager.wat:3:14
  1 │ (module
  2 │   (func $div (export "div") (param $c i32) (param $x i32) (result i32)
  3 │     (select (i32.div_s (i32.const 1) (local.get $x))
    ·              ^^^^^^^^^
    ·      ^^^^^^ This 'select' evaluates both of its operands.
  4 │             (i32.const 0)
  5 │             (local.get $c)))

Because `select` evaluates both branches before the condition, a condition
whose side effects interact with a branch is also reported under `eager-select`:

  $ cat > cond_order.wax <<'WAX'
  > type box = { x: i32 };
  > let g: i32 = 0;
  > fn step() -> i32 { g += 1; 1; }
  > #[export]
  > fn local_tee(x: i32) -> i32 {
  >     (x := 1) ? x : 2;
  > }
  > #[export]
  > fn global_call() -> i32 {
  >     step() ? g : 0;
  > }
  > #[export]
  > fn punned_branch(x: i32) -> &box {
  >     (x := 1) ? { x } : { x: 0 };
  > }
  > WAX
  $ wax check -W eager-select=warning cond_order.wax
  Warning [eager-select]:
    This condition is evaluated after both branches of '?:' (it compiles to a
    'select').
   ──➤  cond_order.wax:6:6
  4 │ #[export]
  5 │ fn local_tee(x: i32) -> i32 {
  6 │     (x := 1) ? x : 2;
    ·      ^^^^^^
    ·                ^ This value is read before the condition runs.
  7 │ }
  8 │ #[export]
  Hint: Use an 'if' expression to evaluate the condition first.
  Warning [eager-select]:
    This condition is evaluated after both branches of '?:' (it compiles to a
    'select').
    ──➤  cond_order.wax:10:5
   8 │ #[export]
   9 │ fn global_call() -> i32 {
  10 │     step() ? g : 0;
     ·     ^^^^^^
     ·              ^ This value is read before the condition runs.
  11 │ }
  12 │ #[export]
  Hint: Use an 'if' expression to evaluate the condition first.
  Warning [eager-select]:
    This condition is evaluated after both branches of '?:' (it compiles to a
    'select').
    ──➤  cond_order.wax:14:6
  12 │ #[export]
  13 │ fn punned_branch(x: i32) -> &box {
  14 │     (x := 1) ? { x } : { x: 0 };
     ·      ^^^^^^
     ·                  ^ This value is read before the condition runs.
  15 │ }
  16 │ 
  Hint: Use an 'if' expression to evaluate the condition first.

Not reported: a call in the condition when the branches only read locals or
immutable globals, a non-calling method, or shadowed inner bindings:

  $ cat > cond_quiet.wax <<'WAX'
  > const K: i32 = 5;
  > let g: i32 = 0;
  > fn step() -> i32 { g += 1; 1; }
  > #[export]
  > fn call_with_locals(a: i32, b: i32) -> i32 {
  >     step() ? a : b;
  > }
  > #[export]
  > fn call_with_const() -> i32 {
  >     step() ? K : 0;
  > }
  > #[export]
  > fn shadowed_param(g: i32) -> i32 {
  >     step() ? g : 0;
  > }
  > #[export]
  > fn shadowed_in_cond(x: i32) -> i32 {
  >     (do { let x = 0; x = 1; x; }) ? x : 0;
  > }
  > #[export]
  > fn shadowed_in_branch() -> i32 {
  >     step() ? (do { let g = 0; g; }) : 0;
  > }
  > #[export]
  > fn non_calling_method(f: f32) -> i32 {
  >     f.trunc_i32_s() ? g : 0;
  > }
  > WAX
  $ wax check -W eager-select=warning cond_quiet.wax
