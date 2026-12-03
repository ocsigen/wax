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

The same warning covers struct descriptors, descriptor branches, and struct
fields written out of declared order:

  $ cat > other_order.wax <<'WAX'
  > #![feature = "custom-descriptors"]
  > rec {
  >     type obj = descriptor obj_desc { x: i32 };
  >     type obj_desc = describes obj {};
  > }
  > type pair = { x: i32, y: i32 };
  > fn make_desc() -> &!obj_desc { make_desc(); }
  > fn compute() -> i32 { 1; }
  > fn get_any() -> &?any { null; }
  > #[export]
  > fn struct_desc_call() -> &obj {
  >     { descriptor(make_desc()) | x: compute() };
  > }
  > #[export]
  > fn struct_desc_trap(a: i32, b: i32) -> &obj {
  >     { descriptor(make_desc()) | x: a /s b };
  > }
  > #[export]
  > fn branch_desc() -> &obj {
  >     'hit: do &obj {
  >         _ = br_on_cast 'hit descriptor(make_desc()) get_any();
  >         unreachable;
  >     }
  > }
  > #[export]
  > fn branch_desc_fail() -> &?any {
  >     'miss: do &?any {
  >         _ = br_on_cast_fail 'miss ?descriptor(make_desc()) get_any();
  >         unreachable;
  >     }
  > }
  > #[export]
  > fn out_of_order_fields() -> &pair {
  >     { y: compute(), x: compute() };
  > }
  > #[export]
  > fn out_of_order_trap(a: i32, b: i32) -> &pair {
  >     { y: compute(), x: a /s b };
  > }
  > WAX
  $ wax check -W call-order=warning other_order.wax
  Warning [call-order]:
    This descriptor is evaluated after the struct's fields, although it is
    written before them.
    ──➤  other_order.wax:12:18
  10 │ #[export]
  11 │ fn struct_desc_call() -> &obj {
  12 │     { descriptor(make_desc()) | x: compute() };
     ·                  ^^^^^^^^^^^
     ·                                    ^^^^^^^^^ This field is evaluated first.
  13 │ }
  14 │ #[export]
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This descriptor is evaluated after the struct's fields, although it is
    written before them.
    ──➤  other_order.wax:16:18
  14 │ #[export]
  15 │ fn struct_desc_trap(a: i32, b: i32) -> &obj {
  16 │     { descriptor(make_desc()) | x: a /s b };
     ·                  ^^^^^^^^^^^
     ·                                    ^^^^^^ This field is evaluated first.
  17 │ }
  18 │ #[export]
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This descriptor is evaluated after the tested value, although it is written
    before it.
    ──➤  other_order.wax:21:40
  19 │ fn branch_desc() -> &obj {
  20 │     'hit: do &obj {
  21 │         _ = br_on_cast 'hit descriptor(make_desc()) get_any();
     ·                                        ^^^^^^^^^^^
     ·                                                     ^^^^^^^^^ This value is evaluated first.
  22 │         unreachable;
  23 │     }
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This descriptor is evaluated after the tested value, although it is written
    before it.
    ──➤  other_order.wax:28:47
  26 │ fn branch_desc_fail() -> &?any {
  27 │     'miss: do &?any {
  28 │         _ = br_on_cast_fail 'miss ?descriptor(make_desc()) get_any();
     ·                                               ^^^^^^^^^^^
     ·                                                            ^^^^^^^^^ This value is evaluated first.
  29 │         unreachable;
  30 │     }
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This field is evaluated after an earlier-declared field, although it is
    written before it.
    ──➤  other_order.wax:34:10
  32 │ #[export]
  33 │ fn out_of_order_fields() -> &pair {
  34 │     { y: compute(), x: compute() };
     ·          ^^^^^^^^^
     ·                        ^^^^^^^^^ This field is evaluated first.
  35 │ }
  36 │ #[export]
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.
  Warning [call-order]:
    This field is evaluated after an earlier-declared field, although it is
    written before it.
    ──➤  other_order.wax:38:10
  36 │ #[export]
  37 │ fn out_of_order_trap(a: i32, b: i32) -> &pair {
  38 │     { y: compute(), x: a /s b };
     ·          ^^^^^^^^^
     ·                        ^^^^^^ This field is evaluated first.
  39 │ }
  40 │ 
  Hint:
    If the order matters, compute this expression first and bind it with 'let'.

Not reported: pure descriptors, `as descriptor(d)` (which is left-to-right),
fields in declared order, and out-of-order fields without conflicting effects:

  $ cat > other_quiet.wax <<'WAX'
  > #![feature = "custom-descriptors"]
  > rec {
  >     type obj = descriptor obj_desc { x: i32 };
  >     type obj_desc = describes obj {};
  > }
  > type pair = { x: i32, y: i32 };
  > fn make_desc() -> &!obj_desc { make_desc(); }
  > fn compute() -> i32 { 1; }
  > fn get_any() -> &?any { null; }
  > #[export]
  > fn struct_desc_pure_d(d: &!obj_desc) -> &obj {
  >     { descriptor(d) | x: compute() };
  > }
  > #[export]
  > fn struct_desc_pure_f() -> &obj {
  >     { descriptor(make_desc()) | x: 1 };
  > }
  > #[export]
  > fn branch_desc_pure(d: &!obj_desc) -> &obj {
  >     'hit: do &obj {
  >         _ = br_on_cast 'hit descriptor(d) get_any();
  >         unreachable;
  >     }
  > }
  > #[export]
  > fn cast_desc_ltr() -> &obj {
  >     get_any() as descriptor(make_desc());
  > }
  > #[export]
  > fn in_order_fields() -> &pair {
  >     { x: compute(), y: compute() };
  > }
  > #[export]
  > fn out_of_order_pure(x: i32, y: i32) -> &pair {
  >     _ = { pair | y: 1, x: compute() };
  >     _ = { pair | y: compute(), x: 1 };
  >     { y, x };
  > }
  > WAX
  $ wax check -W call-order=warning other_quiet.wax
