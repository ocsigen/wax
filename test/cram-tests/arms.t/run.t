An arm of a `match`, `dispatch` or `try` that reaches its end leaves the
construct, like a branch of an `if`, and the values it leaves are the
construct's result. An arm that ends in `fallthrough;` runs on into the next
arm instead. `match` and `dispatch` take a label and a result type, as `if`
does; without a type, an expression-position one infers it.

  $ cat > arms.wax <<'WAX'
  > type point = { x: i32 };
  > type pair = { a: i32, b: i32 };
  > tag e(i32);
  > fn work() {}
  > #[export]
  > fn m(v: &?any) -> i32 {
  >     let r = match v {
  >         p: &point => { p.x; }
  >         q: &pair => { q.a + q.b; }
  >         _ => { 0; }
  >     };
  >     r
  > }
  > #[export]
  > fn l(v: &?any) -> i32 {
  >     'm: match v => i32 {
  >         p: &point => { if p.x <s 0 { br 'm 0; } p.x; }
  >         _ => { 1; }
  >     }
  > }
  > #[export]
  > fn d(k: i32) -> i64 {
  >     let w: i64 = dispatch k ['a, 'b, else 'c] {
  >         'a: { 10; }
  >         'b: { fallthrough; }
  >         'c: { 30; }
  >     };
  >     w
  > }
  > #[export]
  > fn s(k: i32) {
  >     dispatch k ['a, else 'b] {
  >         'a: { work(); }
  >         'b: { work(); work(); }
  >     }
  > }
  > #[export]
  > fn t() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         e => { _ + 1; }
  >         _ => { 2; }
  >     }
  > }
  > WAX
  $ wax arms.wax -f wat
  (type $point (struct (field $x i32)))
  (type $pair (struct (field $a i32) (field $b i32)))
  (tag $e (param i32))
  (func $work)
  (func $m (export "m") (param $v anyref) (result i32)
    (local $r i32) (local $q (ref $pair)) (local $p (ref $point))
    (local.set $r
      (block $join (result i32)
        (block $default
          (local.set $q
            (block $arm_1 (result (ref $pair))
              (local.set $p
                (block $arm (result (ref $point))
                  (drop
                    (br_on_cast $arm_1 anyref (ref $pair)
                      (br_on_cast $arm anyref (ref $point) (local.get $v))))
                  (br $default)))
              (br $join (struct.get $point $x (local.get $p)))))
          (br $join
            (i32.add (struct.get $pair $a (local.get $q))
              (struct.get $pair $b (local.get $q)))))
        (i32.const 0)))
    (local.get $r)
  )
  (func $l (export "l") (param $v anyref) (result i32)
    (local $p (ref $point))
    (block $m (result i32)
      (block $default
        (local.set $p
          (block $arm (result (ref $point))
            (drop (br_on_cast $arm anyref (ref $point) (local.get $v)))
            (br $default)))
        (if (i32.lt_s (struct.get $point $x (local.get $p)) (i32.const 0))
          (then (br $m (i32.const 0))))
        (br $m (struct.get $point $x (local.get $p))))
      (i32.const 1))
  )
  (func $d (export "d") (param $k i32) (result i64)
    (local $w i64)
    (local.set $w
      (block $join (result i64)
        (block $c
          (block $b
            (block $a (br_table $a $b $c (local.get $k)))
            (br $join (i64.const 10))))
        (i64.const 30)))
    (local.get $w)
  )
  (func $s (export "s") (param $k i32)
    (block $join
      (block $b
        (block $a (br_table $a $b (local.get $k)))
        (call $work)
        (br $join))
      (call $work)
      (call $work))
  )
  (func $t (export "t") (result i32)
    (block $join (result i32)
      (block $catch_1
        (block $catch (result i32)
          (br $join
            (try_table (result i32)
              (catch $e $catch) (catch_all $catch_1)
              (call $work)
              (i32.const 0))))
        (br $join (i32.add (i32.const 1))))
      (i32.const 2))
  )

An arm that leaves the construct ends in a branch to an exit block around the
construct's blocks. One that cannot reach its end, because it ends in a
`return` say, gets no branch, and a construct with no arm that exits, no label
and no result type gets no exit block, so code written for the old rule
compiles as before:

  $ cat > old.wax <<'WAX'
  > type point = { x: i32 };
  > #[export]
  > fn f(v: &?any) -> i32 {
  >     match v {
  >         p: &point => { return p.x; }
  >         null => { return 0; }
  >         _ => { return 1; }
  >     }
  > }
  > WAX
  $ wax old.wax -f wat
  (type $point (struct (field $x i32)))
  (func $f (export "f") (param $v anyref) (result i32)
    (local $p (ref $point))
    (block $default
      (block $arm_1
        (local.set $p
          (block $arm (result (ref $point))
            (drop
              (br_on_null $arm_1
                (br_on_cast $arm anyref (ref $point) (local.get $v))))
            (br $default)))
        (return (struct.get $point $x (local.get $p))))
      (return (i32.const 0)))
    (return (i32.const 1))
  )

The decompiler recovers the exit block, and compiling the result gives back
the same code (only the names of the function types differ):

  $ wax arms.wax -o arms.wasm
  $ wax arms.wasm -f wax -o dec.wax
  $ cat dec.wax
  type point = { x: i32 };
  type pair = { a: i32, b: i32 };
  type t = fn();
  type t_2 = fn(&?any) -> i32;
  type t_3 = fn(i32) -> i64;
  type t_4 = fn(i32);
  type t_5 = fn() -> i32;
  fn work() {}
  #[export]
  fn m(v: &?any) -> i32 {
      let r =
          match v {
              p: &point => {
                  p.x;
              }
              q: &pair => {
                  q.a + q.b;
              }
              _ => {
                  0;
              }
          };
      r;
  }
  #[export]
  fn l(v: &?any) -> i32 {
      'm: match v {
          p: &point => {
              if p.x <s 0 {
                  br 'm 0;
              }
              p.x;
          }
          _ => {
              1;
          }
      }
  }
  #[export]
  fn d(k: i32) -> i64 {
      let w: i64 =
          dispatch k [ 'a, 'b, else 'c ] {
              'a: {
                  10;
              }
              'b: {
                  fallthrough;
              }
              'c: {
                  30;
              }
          };
      w;
  }
  #[export]
  fn s(k: i32) {
      dispatch k [ 'a, else 'b ] {
          'a: {
              work();
          }
          'b: {
              work();
              work();
          }
      }
  }
  #[export]
  fn t() -> i32 {
      try {
          work();
          0;
      } catch {
          e => {
              _ + 1;
          }
          _ => {
              2;
          }
      }
  }
  tag e: t_4 ;
  $ wax dec.wax -o dec.wasm
  $ wax arms.wasm -f wat | grep -v '^(type\|^(tag' > a.wat
  $ wax dec.wasm -f wat | grep -v '^(type\|^(tag' > b.wat
  $ diff a.wat b.wat

An arm that exits must leave what the construct produces, as a branch of an
`if` must:

  $ cat > exits.wax <<'WAX'
  > fn log(x: i32) {}
  > #[export]
  > fn f(v: &?any) -> i32 {
  >     let r = match v {
  >         null => { log(1); }
  >         _ => { 0; }
  >     };
  >     r
  > }
  > #[export]
  > fn g(v: &?any) -> i32 {
  >     match v => i32 {
  >         null => { 1; 2; }
  >         _ => { 0; }
  >     }
  > }
  > WAX
  $ wax check exits.wax
  Error: Expecting 1 returned value(s) from the stack, but there are 0.
   ──➤  exits.wax:5:27
  3 │ fn f(v: &?any) -> i32 {
  4 │     let r = match v {
  5 │         null => { log(1); }
    ·                           ^
  6 │         _ => { 0; }
  7 │     };
  Error: This value remains on the stack.
    ──➤  exits.wax:13:19
  11 │ fn g(v: &?any) -> i32 {
  12 │     match v => i32 {
  13 │         null => { 1; 2; }
     ·                   ^
  14 │         _ => { 0; }
  15 │     }
  [128]

An arm that ends in `fallthrough;` must leave what the next arm takes: for a
`match`, the value that arm binds (or nothing before the default); for a `try`,
that arm's payload; for a `dispatch`, nothing. The error says so:

  $ cat > errors.wax <<'WAX'
  > type point = { x: i32 };
  > type pair = { a: i32, b: i32 };
  > tag a();
  > tag b();
  > tag n(i32);
  > fn work() {}
  > fn log(x: i32) {}
  > #[export]
  > fn m1(v: &?any) -> i32 {
  >     match v {
  >         null => { log(1); fallthrough; }
  >         p: &point => { return p.x; }
  >         _ => { return 0; }
  >     }
  > }
  > #[export]
  > fn m2(v: &?any) -> i32 {
  >     match v {
  >         p: &point => { 5; fallthrough; }
  >         q: &pair => { return q.a; }
  >         _ => { return 0; }
  >     }
  > }
  > #[export]
  > fn t1() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         a => { 1; fallthrough; }
  >         b => { 2; }
  >     }
  > }
  > #[export]
  > fn t2() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         a => { log(1); fallthrough; }
  >         n => { _ + 1; }
  >     }
  > }
  > #[export]
  > fn d(k: i32) {
  >     dispatch k ['a, else 'b] {
  >         'a: { 1; fallthrough; }
  >         'b: { work(); }
  >     }
  > }
  > WAX
  $ wax check errors.wax 2>&1 | grep -A3 '^Error'
  Error:
    This arm runs on into the next arm, which takes a value that this arm does
    not leave.
    ──➤  errors.wax:11:40
  --
  Error:
    This arm runs on into the next arm with this value, of type 'number', but
    that arm takes '&pair'.
    ──➤  errors.wax:19:24
  --
  Error:
    This arm runs on into the next arm with this value, but that arm takes
    nothing.
    ──➤  errors.wax:27:16
  --
  Error:
    This arm runs on into the next arm, which takes a value that this arm does
    not leave.
    ──➤  errors.wax:34:37
  --
  Error:
    This arm runs on into the next arm with this value, but that arm takes
    nothing.
    ──➤  errors.wax:41:15

`fallthrough;` can only end an arm that another arm follows:

  $ cat > misplaced.wax <<'WAX'
  > fn work() {}
  > #[export]
  > fn f(k: i32) {
  >     dispatch k ['a, else 'b] {
  >         'a: { fallthrough; work(); }
  >         'b: { work(); fallthrough; }
  >     }
  >     fallthrough;
  > }
  > WAX
  $ wax check misplaced.wax
  Error: 'fallthrough' is not allowed here.
   ──➤  misplaced.wax:5:15
  3 │ fn f(k: i32) {
  4 │     dispatch k ['a, else 'b] {
  5 │         'a: { fallthrough; work(); }
    ·               ^^^^^^^^^^^
  6 │         'b: { work(); fallthrough; }
  7 │     }
  Hint:
    It can only end an arm of a 'match', 'dispatch' or 'try' that is followed by
    another arm.
  Error: 'fallthrough' is not allowed here.
   ──➤  misplaced.wax:6:23
  4 │     dispatch k ['a, else 'b] {
  5 │         'a: { fallthrough; work(); }
  6 │         'b: { work(); fallthrough; }
    ·                       ^^^^^^^^^^^
  7 │     }
  8 │     fallthrough;
  Hint:
    It can only end an arm of a 'match', 'dispatch' or 'try' that is followed by
    another arm.
  Error: 'fallthrough' is not allowed here.
    ──➤  misplaced.wax:8:5
   6 │         'b: { work(); fallthrough; }
   7 │     }
   8 │     fallthrough;
     ·     ^^^^^^^^^^^
   9 │ }
  10 │ 
  Hint:
    It can only end an arm of a 'match', 'dispatch' or 'try' that is followed by
    another arm.
  [128]

`fallthrough` is a keyword:

  $ cat > keyword.wax <<'WAX'
  > fn f() { let fallthrough = 1; }
  > WAX
  $ wax check keyword.wax
  Error: Expecting '(' or a binding name.
   ──➤  keyword.wax:1:14
  1 │ fn f() { let fallthrough = 1; }
    ·              ^^^^^^^^^^^
  2 │ 
  [128]

A `match` labelled `'default` (or `'arm`) avoids capturing its own label in the
lowered blocks, and a `dispatch` case cannot share the dispatch's own label:

  $ cat > labels.wax <<'WAX'
  > #[export]
  > fn m(v: &?any) -> i32 {
  >     'default: match v => i32 {
  >         null => { 1; }
  >         _ => { 2; }
  >     }
  > }
  > WAX
  $ wax labels.wax -f wat
  (func $m (export "m") (param $v anyref) (result i32)
    (block $default (result i32)
      (block $default1
        (block $arm (drop (br_on_null $arm (local.get $v))) (br $default1))
        (br $default (i32.const 1)))
      (i32.const 2))
  )
  $ cat > clash.wax <<'WAX'
  > #[export]
  > fn d(k: i32) -> i32 {
  >     'b: dispatch k ['a, else 'b] => i32 {
  >         'a: { 1; }
  >         'b: { 2; }
  >     }
  > }
  > WAX
  $ wax check clash.wax 2>&1 | grep -A3 '^Error'
  Error: A dispatch case cannot share the dispatch's own label 'b'.
   ──➤  clash.wax:5:9
  1 │ #[export]
  2 │ fn d(k: i32) -> i32 {

Unused labels on `match` and `dispatch` are reported even when arms exit:

  $ cat > unused_label.wax <<'WAX'
  > #[export]
  > fn f1(v: &?any) {
  >     'm1: match v {
  >         null => { return; }
  >         _ => { return; }
  >     }
  > }
  > #[export]
  > fn f2(v: &?any) -> i32 {
  >     'm2: match v => i32 {
  >         null => { 1; }
  >         _ => { 2; }
  >     }
  > }
  > #[export]
  > fn f3(k: i32) -> i32 {
  >     'd3: dispatch k ['a, else 'b] => i32 {
  >         'a: { 1; }
  >         'b: { 2; }
  >     }
  > }
  > WAX
  $ wax check -W unused-label=warning unused_label.wax 2>&1 | grep '^Warning'
  Warning [unused-label]: The label 'm1' is never used.
  Warning [unused-label]: The label 'm2' is never used.
  Warning [unused-label]: The label 'd3' is never used.

Decompiling keeps `br 'join` when it discards values sitting below its operand
(such as an unused `try` tag payload or a leftover stack value), and absorbs
an unlabelled value-producing block around a `match`:

  $ cat > decomp_edges.wat <<'WAT'
  > (module
  >   (tag $e (param i32))
  >   (func (export "try_discard") (result i32)
  >     (block $join (result i32)
  >       (block $catch_1
  >         (block $catch (result i32)
  >           (br $join
  >             (try_table (result i32) (catch $e $catch) (catch_all $catch_1)
  >               (i32.const 0))))
  >         (br $join (i32.const 1)))
  >       (i32.const 2)))
  >   (func (export "disp_discard") (param $k i32) (result i32)
  >     (block $join (result i32)
  >       (block $b
  >         (block $a (br_table $a $b (local.get $k)))
  >         (i32.const 99)
  >         (br $join (i32.const 1)))
  >       (i32.const 2)))
  >   (func (export "unlabelled") (param $v anyref) (result i32)
  >     (block (result i32)
  >       (block $default
  >         (block $arm (drop (br_on_null $arm (local.get $v))) (br $default))
  >         (return (i32.const 1)))
  >       (i32.const 2)))
  > )
  > WAT
  $ wax decomp_edges.wat -f wax -o decomp_edges.wax
  $ cat decomp_edges.wax
  tag e(i32);
  #[export]
  fn try_discard() -> i32 {
      'join: try {
          0;
      } catch {
          e => {
              br 'join 1;
          }
          _ => {
              2;
          }
      }
  }
  #[export]
  fn disp_discard(k: i32) -> i32 {
      'join: dispatch k [ 'a, else 'b ] {
          'a: {
              99;
              br 'join 1;
          }
          'b: {
              2;
          }
      }
  }
  #[export]
  fn unlabelled(v: &?any) -> i32 {
      match v => i32 {
          null => {
              return 1;
          }
          _ => {
              2;
          }
      }
  }
  $ wax check decomp_edges.wax

Checking a `match`/`dispatch` against a wider local annotation preserves the
annotation when the arms infer a narrower type, and flags genuinely redundant
`=> T` result annotations:

  $ cat > reinfer.wax <<'WAX'
  > type point = { x: i32 };
  > #[export]
  > fn wider(v: &?any, p2: &point) -> &?any {
  >     let x: &?any = match v {
  >         p: &point => { p; }
  >         _ => { p2; }
  >     };
  >     x = null;
  >     x
  > }
  > #[export]
  > fn redundant(v: &?any, k: i32) -> i32 {
  >     let a: i32 = match v => i32 { null => { 1; } _ => { 2; } };
  >     let b: i32 = dispatch k ['a, else 'b] => i32 { 'a: { 1; } 'b: { 2; } };
  >     a + b
  > }
  > WAX
  $ wax check -W redundant-annotation=warning reinfer.wax 2>&1 | grep -E '^(Suggestion|Warning|Error)'
  Suggestion [redundant-annotation]:
  Suggestion [redundant-annotation]:
  Suggestion [redundant-annotation]:
  Suggestion [redundant-annotation]:
  $ wax reinfer.wax -o reinfer.wasm
  $ wax reinfer.wasm -f wax -o reinfer_dec.wax
  $ wax check reinfer_dec.wax 2>&1 | grep '^Error' || true

Divergent `match`/`dispatch` tails inside inferred blocks and stack-switching
operands receive their enclosing result type, and an unbound `dispatch` result
type recovers without crashing:

  $ cat > divergent.wax <<'WAX'
  > type f = fn(i32);
  > type c = cont f;
  > #[export]
  > fn in_if(cond: i32, v: &?any) -> i32 {
  >     let x = if cond {
  >         'm: match v {
  >             null => { return 1; }
  >             _ => { return 2; }
  >         }
  >     } else {
  >         3
  >     };
  >     x
  > }
  > #[export]
  > fn in_arm(v: &?any) -> i32 {
  >     let x = match v {
  >         null => { 'b: do { return 1; } }
  >         _ => { 2; }
  >     };
  >     x
  > }
  > #[export]
  > fn in_resume(v: &?any, k: &c) {
  >     k.resume('h: match v { null => { return; } _ => { return; } });
  > }
  > WAX
  $ wax divergent.wax -o divergent.wasm
  $ wax check divergent.wasm 2>&1 | grep '^Error' || true
  $ cat > bad_dispatch.wax <<'WAX'
  > fn f(k: i32) {
  >     dispatch k ['a, else 'b] => &bogus {
  >         'a: { null; }
  >         'b: { null; }
  >     }
  > }
  > WAX
  $ wax check bad_dispatch.wax 2>&1 | grep '^Error'
  Error: The type 'bogus' is not bound.
