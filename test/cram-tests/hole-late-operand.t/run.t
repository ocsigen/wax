An operand that WebAssembly evaluates after the others (the function of a call
through a reference, a continuation, a struct descriptor) cannot be a hole when
an operand written after it already produces a value.

  $ wax check -W unused-field=hidden call.wax
  Error:
    This expression is evaluated before the hole '_', although it is written
    after it.
   ──➤  call.wax:4:27
  2 │ fn pick() -> &cb { pick() }
  3 │ fn arg() -> i32 { 1 }
  4 │ fn f() -> i32 { pick(); _(arg()) }
    ·                           ^^^
    ·                         ^ This hole stands for the function called, which is evaluated after the arguments.
  5 │ fn g() -> i32 { pick(); (_ as &cb)(arg()) }
  6 │ 
  Hint:
    Bind that value to a local first, with 'let', and use the local in place of
    the hole.
  Error:
    This expression is evaluated before the hole '_', although it is written
    after it.
   ──➤  call.wax:5:36
  3 │ fn arg() -> i32 { 1 }
  4 │ fn f() -> i32 { pick(); _(arg()) }
  5 │ fn g() -> i32 { pick(); (_ as &cb)(arg()) }
    ·                                    ^^^
    ·                          ^^^^^^^^ This is the function called, which is evaluated after the arguments.
  6 │ 
  Hint:
    Bind that value to a local first, with 'let', and use the local in place of
    the hole.
  [128]
  $ wax check -W unused-field=hidden resume.wax
  Error:
    This expression is evaluated before the hole '_', although it is written
    after it.
   ──➤  resume.wax:7:32
  5 │ fn mk() -> &k1 { mk() }
  6 │ fn arg() -> i32 { 1 }
  7 │ fn r() -> i32 { mk(); _.resume(arg()); }
    ·                                ^^^
    ·                       ^ This hole stands for the continuation, which is evaluated after the arguments.
  8 │ fn b() -> &k0 { mk(); k0::bind(arg(), _); }
  9 │ 
  Hint:
    Bind that value to a local first, with 'let', and use the local in place of
    the hole.
  Error:
    This expression is evaluated before the hole '_', although it is written
    after it.
   ──➤  resume.wax:8:32
  6 │ fn arg() -> i32 { 1 }
  7 │ fn r() -> i32 { mk(); _.resume(arg()); }
  8 │ fn b() -> &k0 { mk(); k0::bind(arg(), _); }
    ·                                ^^^
    ·                                       ^ This hole stands for the continuation, which is evaluated after the arguments.
  9 │ 
  Hint:
    Bind that value to a local first, with 'let', and use the local in place of
    the hole.
  [128]
  $ wax check -W unused-field=hidden --feature custom-descriptors descriptor.wax
  Error:
    This expression is evaluated before the hole '_', although it is written
    after it.
   ──➤  descriptor.wax:7:40
  5 │ fn mk() -> &!b { mk() }
  6 │ fn val() -> i32 { 1 }
  7 │ fn d() { mk(); _ = { descriptor(_)| f: val() }; }
    ·                                        ^^^
    ·                                 ^ This hole stands for the descriptor, which is evaluated after the fields.
  8 │ 
  Hint:
    Bind that value to a local first, with 'let', and use the local in place of
    the hole.
  [128]
