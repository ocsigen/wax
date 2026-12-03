Named payload and `&exn` bindings in structured `try ... catch` arms.

  $ cat > bindings.wax <<'WAX'
  > tag overflow(i32);
  > tag pair(i32, i64);
  > tag timeout();
  > tag jsexc(&eq);
  > tag ocamlexc(&eq);
  > 
  > fn work(k: i32) -> i32 {
  >     if k == 1 { throw overflow(k); }
  >     if k == 2 { throw pair(k, 10); }
  >     if k == 3 { throw timeout(); }
  >     k;
  > }
  > 
  > fn wrap(e: &eq) -> &eq { e; }
  > 
  > #[export]
  > fn basic(k: i32) -> i32 {
  >     try i32 {
  >         work(k);
  >     } catch {
  >         overflow(code) => { code + 1; }
  >         pair(a, b) => { a + (b as i32); }
  >         timeout() => { 0 - 1; }
  >         _ => { 0; }
  >     }
  > }
  > 
  > #[export]
  > fn discards_and_refs(k: i32) -> i32 {
  >     try i32 {
  >         work(k);
  >     } catch {
  >         overflow(code) & exn => {
  >             if code == 0 { throw_ref exn; }
  >             code;
  >         }
  >         pair(a, _) & _ => { a; }
  >         timeout & _ => { 0 - 2; }
  >         _ & exn => { throw_ref exn; }
  >     }
  > }
  > 
  > #[export]
  > fn ref_only_on_payload(k: i32) -> i32 {
  >     try i32 {
  >         work(k);
  >     } catch {
  >         overflow & exn => {
  >             if k == 0 { throw_ref exn; }
  >             _ + 10;
  >         }
  >         _ => { 0; }
  >     }
  > }
  > 
  > #[export]
  > fn fallthrough_bindings(p: i32) -> &eq {
  >     try &eq {
  >         throw jsexc(p as &i31);
  >     } catch {
  >         jsexc(e) => { wrap(e); fallthrough; }
  >         ocamlexc(e) => { e; }
  >     }
  > }
  > 
  > #[export]
  > fn fallthrough_discard(k: i32) -> i32 {
  >     try i32 {
  >         work(k);
  >     } catch {
  >         overflow(_) => { fallthrough; }
  >         _ => { 99; }
  >     }
  > }
  > 
  > #[export]
  > fn scoping(code: i32) -> i32 {
  >     let r = try i32 {
  >         work(code);
  >     } catch {
  >         overflow(code) => { code + 100; }
  >         timeout => { code + 1; }
  >         _ => { code; }
  >     };
  >     r + code;
  > }
  > 
  > #[export]
  > fn shared_local(k: i32) -> i32 {
  >     let out: i32;
  >     try {
  >         _ = work(k);
  >     } catch {
  >         overflow => { out = _; }
  >         _ => { out = 0; }
  >     }
  >     out;
  > }
  > WAX

Type-check and inspect WAT lowering:

  $ wax check bindings.wax
  $ wax --validate bindings.wax -f wat
  (tag $overflow (param i32))
  (tag $pair (param i32 i64))
  (tag $timeout)
  (tag $jsexc (param (ref eq)))
  (tag $ocamlexc (param (ref eq)))
  
  (func $work (param $k i32) (result i32)
    (if (i32.eq (local.get $k) (i32.const 1))
      (then (throw $overflow (local.get $k))))
    (if (i32.eq (local.get $k) (i32.const 2))
      (then (throw $pair (local.get $k) (i64.const 10))))
    (if (i32.eq (local.get $k) (i32.const 3)) (then (throw $timeout)))
    (local.get $k)
  )
  
  (func $wrap (param $e (ref eq)) (result (ref eq)) (local.get $e))
  
  (func $basic (export "basic") (param $k i32) (result i32)
    (local $code i32) (local $b i64) (local $a i32)
    (block $join (result i32)
      (block $catch_3
        (block $catch_2
          (block $catch_1 (result i32 i64)
            (block $catch (result i32)
              (br $join
                (try_table (result i32)
                  (catch $overflow $catch) (catch $pair $catch_1)
                  (catch $timeout $catch_2) (catch_all $catch_3)
                  (call $work (local.get $k)))))
            (local.set $code)
            (br $join (i32.add (local.get $code) (i32.const 1))))
          (local.set $b)
          (local.set $a)
          (br $join (i32.add (local.get $a) (i32.wrap_i64 (local.get $b)))))
        (br $join (i32.sub (i32.const 0) (i32.const 1))))
      (i32.const 0))
  )
  
  (func $discards_and_refs (export "discards_and_refs")
    (param $k i32) (result i32)
    (local $exn (ref exn)) (local $code i32) (local $a i32)
    (local $exn_2 (ref exn))
    (block $join (result i32)
      (block $catch_3 (result (ref exn))
        (block $catch_2 (result (ref exn))
          (block $catch_1 (result i32 i64 (ref exn))
            (block $catch (result i32 (ref exn))
              (br $join
                (try_table (result i32)
                  (catch_ref $overflow $catch) (catch_ref $pair $catch_1)
                  (catch_ref $timeout $catch_2) (catch_all_ref $catch_3)
                  (call $work (local.get $k)))))
            (local.set $exn)
            (local.set $code)
            (if (i32.eq (local.get $code) (i32.const 0))
              (then (throw_ref (local.get $exn))))
            (br $join (local.get $code)))
          (drop)
          (drop)
          (local.set $a)
          (br $join (local.get $a)))
        (drop)
        (br $join (i32.sub (i32.const 0) (i32.const 2))))
      (local.set $exn_2)
      (throw_ref (local.get $exn_2)))
  )
  
  (func $ref_only_on_payload (export "ref_only_on_payload")
    (param $k i32) (result i32)
    (local $exn (ref exn))
    (block $join (result i32)
      (block $catch_1
        (block $catch (result i32 (ref exn))
          (br $join
            (try_table (result i32)
              (catch_ref $overflow $catch) (catch_all $catch_1)
              (call $work (local.get $k)))))
        (local.set $exn)
        (if (i32.eq (local.get $k) (i32.const 0))
          (then (throw_ref (local.get $exn))))
        (br $join (i32.add (i32.const 10))))
      (i32.const 0))
  )
  
  (func $fallthrough_bindings (export "fallthrough_bindings")
    (param $p i32) (result (ref eq))
    (local $e (ref eq)) (local $e_2 (ref eq))
    (block $join (result (ref eq))
      (block $catch_1 (result (ref eq))
        (block $catch (result (ref eq))
          (br $join
            (try_table (result (ref eq))
              (catch $jsexc $catch) (catch $ocamlexc $catch_1)
              (throw $jsexc (ref.i31 (local.get $p))))))
        (local.set $e)
        (call $wrap (local.get $e)))
      (local.set $e_2)
      (local.get $e_2))
  )
  
  (func $fallthrough_discard (export "fallthrough_discard")
    (param $k i32) (result i32)
    (block $join (result i32)
      (block $catch_1
        (block $catch (result i32)
          (br $join
            (try_table (result i32)
              (catch $overflow $catch) (catch_all $catch_1)
              (call $work (local.get $k)))))
        (drop))
      (i32.const 99))
  )
  
  (func $scoping (export "scoping") (param $code i32) (result i32)
    (local $r i32) (local $code_2 i32)
    (local.set $r
      (block $join (result i32)
        (block $catch_2
          (block $catch_1
            (block $catch (result i32)
              (br $join
                (try_table (result i32)
                  (catch $overflow $catch) (catch $timeout $catch_1)
                  (catch_all $catch_2)
                  (call $work (local.get $code)))))
            (local.set $code_2)
            (br $join (i32.add (local.get $code_2) (i32.const 100))))
          (br $join (i32.add (local.get $code) (i32.const 1))))
        (local.get $code)))
    (i32.add (local.get $r) (local.get $code))
  )
  
  (func $shared_local (export "shared_local") (param $k i32) (result i32)
    (local $out i32)
    (block $join
      (block $catch_1
        (block $catch (result i32)
          (try_table
            (catch $overflow $catch) (catch_all $catch_1)
            (drop (call $work (local.get $k))))
          (br $join))
        (local.set $out)
        (br $join))
      (local.set $out (i32.const 0)))
    (local.get $out)
  )

Format idempotence:

  $ wax format bindings.wax > fmt.wax
  $ wax format fmt.wax > fmt2.wax
  $ diff -u fmt.wax fmt2.wax

Round-trip through Wasm binary: arm-local bindings and discards recover to
catch arm headers, while a local shared outside the arm stays an assignment,
and re-compiling reproduces the exact same binary:

  $ wax bindings.wax -o bindings.wasm
  $ wax bindings.wasm -f wax -o dec.wax
  $ cat dec.wax
  type t = fn(i32) -> i32;
  type t_2 = fn(&eq) -> &eq;
  type t_3 = fn(i32) -> &eq;
  type t_4 = fn() -> (i32, i64);
  type t_5 = fn() -> (i32, &exn);
  type t_6 = fn() -> (i32, i64, &exn);
  type t_7 = fn(i32);
  type t_8 = fn(i32, i64);
  type t_9 = fn();
  type t_10 = fn(&eq);
  fn work(k: i32) -> i32 {
      if k == 1 {
          throw overflow(k);
      }
      if k == 2 {
          throw pair(k, 10);
      }
      if k == 3 {
          throw timeout();
      }
      k;
  }
  fn wrap(e: &eq) -> &eq {
      e;
  }
  #[export]
  fn basic(k: i32) -> i32 {
      try {
          work(k);
      } catch {
          overflow(code) => {
              code + 1;
          }
          pair(a, b) => {
              a + b as i32;
          }
          timeout => {
              0 - 1;
          }
          _ => {
              0;
          }
      }
  }
  #[export]
  fn discards_and_refs(k: i32) -> i32 {
      try {
          work(k);
      } catch {
          overflow(code) & exn => {
              if code == 0 {
                  throw_ref exn;
              }
              code;
          }
          pair(a, _) & _ => {
              a;
          }
          timeout & _ => {
              0 - 2;
          }
          _ & exn_2 => {
              throw_ref exn_2;
          }
      }
  }
  #[export]
  fn ref_only_on_payload(k: i32) -> i32 {
      try {
          work(k);
      } catch {
          overflow & exn => {
              if k == 0 {
                  throw_ref exn;
              }
              _ + 10;
          }
          _ => {
              0;
          }
      }
  }
  #[export]
  fn fallthrough_bindings(p: i32) -> &eq {
      try {
          throw jsexc(p as &i31);
      } catch {
          jsexc(e) => {
              wrap(e);
              fallthrough;
          }
          ocamlexc(e_2) => {
              e_2;
          }
      }
  }
  #[export]
  fn fallthrough_discard(k: i32) -> i32 {
      try {
          work(k);
      } catch {
          overflow(_) => {
              fallthrough;
          }
          _ => {
              99;
          }
      }
  }
  #[export]
  fn scoping(code: i32) -> i32 {
      let r =
          try {
              work(code);
          } catch {
              overflow(code_2) => {
                  code_2 + 100;
              }
              timeout => {
                  code + 1;
              }
              _ => {
                  code;
              }
          };
      r + code;
  }
  #[export]
  fn shared_local(k: i32) -> i32 {
      let out: i32;
      try {
          _ = work(k);
      } catch {
          overflow => {
              out = _;
          }
          _ => {
              out = 0;
          }
      }
      out;
  }
  tag overflow: t_7 ;
  tag pair: t_8 ;
  tag timeout: t_9 ;
  tag jsexc: t_10 ;
  tag ocamlexc: t_10 ;
  $ wax dec.wax -o dec.wasm
  $ wax dec.wasm -f wax -o dec2.wax
  $ diff -u dec.wax dec2.wax
  $ wax dec2.wax -o dec2.wasm
  $ cmp dec.wasm dec2.wasm

Diagnostics — arity mismatch, duplicate bindings, unbound tag without cascade,
unused binding warning, and payload binding without `&` binding:

  $ cat > errors.wax <<'WAX'
  > tag overflow(i32);
  > tag pair(i32, i64);
  > tag timeout();
  > fn work() {}
  > fn bad_counts() {
  >     try { work(); } catch {
  >         overflow(a, b) => { _ = a; _ = b; }
  >         pair(a) => { _ = a; }
  >         timeout(x) => { _ = x; }
  >     }
  > }
  > fn bad_dups() {
  >     try { work(); } catch {
  >         pair(x, x) => { _ = x; }
  >         overflow(e) & e => { _ = e; }
  >     }
  > }
  > fn bad_tag() {
  >     try { work(); } catch {
  >         missing(x) => { _ = x; }
  >     }
  > }
  > WAX
  $ wax check errors.wax
  Error: This catch arm binds 2 values, but tag 'overflow' carries 1 value.
   ──➤  errors.wax:7:17
  5 │ fn bad_counts() {
  6 │     try { work(); } catch {
  7 │         overflow(a, b) => { _ = a; _ = b; }
    ·                 ^^^^^^
  8 │         pair(a) => { _ = a; }
  9 │         timeout(x) => { _ = x; }
  Error: This catch arm binds 1 value, but tag 'pair' carries 2 values.
    ──➤  errors.wax:8:13
   6 │     try { work(); } catch {
   7 │         overflow(a, b) => { _ = a; _ = b; }
   8 │         pair(a) => { _ = a; }
     ·             ^^^
   9 │         timeout(x) => { _ = x; }
  10 │     }
  Error: This catch arm binds 1 value, but tag 'timeout' carries 0 values.
    ──➤  errors.wax:9:16
   7 │         overflow(a, b) => { _ = a; _ = b; }
   8 │         pair(a) => { _ = a; }
   9 │         timeout(x) => { _ = x; }
     ·                ^^^
  10 │     }
  11 │ }
  Error: Several catch bindings have the same name 'x'.
    ──➤  errors.wax:14:17
  12 │ fn bad_dups() {
  13 │     try { work(); } catch {
  14 │         pair(x, x) => { _ = x; }
     ·                 ^
     ·              ^ other binding here
  15 │         overflow(e) & e => { _ = e; }
  16 │     }
  Error: Several catch bindings have the same name 'e'.
    ──➤  errors.wax:15:23
  13 │     try { work(); } catch {
  14 │         pair(x, x) => { _ = x; }
  15 │         overflow(e) & e => { _ = e; }
     ·                       ^
     ·                  ^ other binding here
  16 │     }
  17 │ }
  Error: The tag 'missing' is not bound.
    ──➤  errors.wax:20:9
  18 │ fn bad_tag() {
  19 │     try { work(); } catch {
  20 │         missing(x) => { _ = x; }
     ·         ^^^^^^^
  21 │     }
  22 │ }
  [128]

  $ cat > syntax_err.wax <<'WAX'
  > tag overflow(i32);
  > fn work() {}
  > fn f() {
  >     try { work(); } catch {
  >         overflow(code) & => { _ = code; }
  >     }
  > }
  > WAX
  $ wax check syntax_err.wax
  Error: Expecting a catch binding.
   ──➤  syntax_err.wax:5:26
  3 │ fn f() {
  4 │     try { work(); } catch {
  5 │         overflow(code) & => { _ = code; }
    ·                          ^^
  6 │     }
  7 │ }
  [128]

  $ cat > unused.wax <<'WAX'
  > tag overflow(i32);
  > fn work() {}
  > #[export]
  > fn f() {
  >     try { work(); } catch {
  >         overflow(unused_code) => {}
  >         _ & _ignored => {}
  >     }
  > }
  > WAX
  $ wax check unused.wax
  Warning [unused-local]: The local variable 'unused_code' is never used.
   ──➤  unused.wax:6:18
  4 │ fn f() {
  5 │     try { work(); } catch {
  6 │         overflow(unused_code) => {}
    ·                  ^^^^^^^^^^^
  7 │         _ & _ignored => {}
  8 │     }
