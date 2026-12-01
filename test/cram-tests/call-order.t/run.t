A call through a function reference, a table or a continuation evaluates its
arguments before the reference, table index or continuation. That is reported
when the late operand has a side effect and an argument has one or may trap:

  $ cat > calls.wax <<'WAX'
  > type cb = fn(i32) -> i32;
  > table tab: &?func [4];
  > fn pick() -> &cb { pick() }
  > fn arg() -> i32 { 1 }
  > #[export]
  > fn f1() -> i32 { pick()(arg()) }
  > #[export]
  > fn f2() -> i32 { (tab[arg()] as &?cb)(arg()) }
  > #[export]
  > fn f3(x: i32, y: i32) -> i32 { pick()(x /s y) }
  > type task = fn(i32) -> i32;
  > type k = cont task;
  > fn get_k() -> &k { get_k() }
  > #[export]
  > fn f4() -> i32 { get_k().resume(arg()) }
  > WAX
  $ wax check -W call-order=warning calls.wax
  Warning [call-order]:
    This expression is evaluated after the call's arguments, although it is
    written before them.
   ──➤  calls.wax:6:18
  4 │ fn arg() -> i32 { 1 }
  5 │ #[export]
  6 │ fn f1() -> i32 { pick()(arg()) }
    ·                  ^^^^^^
    ·                         ^^^^^ This argument is evaluated first.
  7 │ #[export]
  8 │ fn f2() -> i32 { (tab[arg()] as &?cb)(arg()) }
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This expression is evaluated after the call's arguments, although it is
    written before them.
    ──➤  calls.wax:8:23
   6 │ fn f1() -> i32 { pick()(arg()) }
   7 │ #[export]
   8 │ fn f2() -> i32 { (tab[arg()] as &?cb)(arg()) }
     ·                       ^^^^^
     ·                                       ^^^^^ This argument is evaluated first.
   9 │ #[export]
  10 │ fn f3(x: i32, y: i32) -> i32 { pick()(x /s y) }
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This expression is evaluated after the call's arguments, although it is
    written before them.
    ──➤  calls.wax:10:32
   8 │ fn f2() -> i32 { (tab[arg()] as &?cb)(arg()) }
   9 │ #[export]
  10 │ fn f3(x: i32, y: i32) -> i32 { pick()(x /s y) }
     ·                                ^^^^^^
     ·                                       ^^^^^^ This argument is evaluated first.
  11 │ type task = fn(i32) -> i32;
  12 │ type k = cont task;
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This expression is evaluated after the call's arguments, although it is
    written before them.
    ──➤  calls.wax:15:18
  13 │ fn get_k() -> &k { get_k() }
  14 │ #[export]
  15 │ fn f4() -> i32 { get_k().resume(arg()) }
     ·                  ^^^^^^^
     ·                                 ^^^^^ This argument is evaluated first.
  16 │ 
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.

Not reported: a reference held in a local, a table call whose index has no
side effect (the table read happens at the call either way), and arguments
that cannot be observed:

  $ cat > quiet.wax <<'WAX'
  > type cb = fn(i32) -> i32;
  > table tab: &?func [4];
  > fn pick() -> &cb { pick() }
  > fn arg() -> i32 { 1 }
  > #[export]
  > fn f1(r: &cb) -> i32 { r(arg()) }
  > #[export]
  > fn f2(i: i32) -> i32 { (tab[i] as &?cb)(arg()) }
  > #[export]
  > fn f3(x: i32) -> i32 { pick()(x) }
  > WAX
  $ wax check -W call-order=warning quiet.wax
