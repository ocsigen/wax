A trapping truncation (`f.trunc_iN_s()` / `f.trunc_iN_u()`) is a float-to-int
trunc, so its receiver must be a float. A bare float literal carries the abstract
`float` type; it must still be accepted (defaulting to f64), so the
`iN.trunc_fM_s` a decompiled `fM.const` produces round-trips instead of being
rejected as "float cannot be cast". (Regression: smith-found round-trip failure.)

  $ wax -i wasm -f wax trunc.wasm
  type t = fn() -> i64;
  type t_2 = fn() -> i32;
  #[export]
  fn s() -> i64 {
      (0x1.8p+0).trunc_i64_s();
  }
  #[export]
  fn u() -> i32 {
      (0x1.4p+1).trunc_i32_u();
  }
  #[export]
  fn ext() -> i64 {
      (0x1.cp+1).trunc_i64_s() as i32 as i64_s;
  }

The decompiled Wax recompiles to a valid module.

  $ wax -i wasm -f wax trunc.wasm -o trunc.wax
  $ wax -i wax -f wasm trunc.wax -o out.wasm --validate
  $ wax -i wasm -f wat out.wasm --validate | grep -c trunc
  3

A trapping truncation still requires a float receiver: an integer is rejected.

  $ printf 'fn f(x: i64) -> i32 {\n    x.trunc_i32_s();\n}\n' > bad.wax
  $ wax -i wax -f wasm bad.wax -o /dev/null --validate
  Error: This operation cannot be applied to a value of type 'i64'.
   ──➤  bad.wax:2:7
  1 │ fn f(x: i64) -> i32 {
  2 │     x.trunc_i32_s();
    ·       ^^^^^^^^^^^
  3 │ }
  4 │ 
  [128]
