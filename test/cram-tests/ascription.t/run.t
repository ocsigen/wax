The parenthesized type ascription (e : t): a static assertion that e's type is
a subtype of t, with result type t. It never lowers to an instruction, and —
unlike a cast — an ascribed bare hole claims no pending value: it grounds a
value of type t off the polymorphic floor (the type-independent
generalization of the bottom-cast dead-code pin).

Subsumption and literal pinning; the ascription survives formatting and lowers
to nothing:

  $ cat > ok.wax <<'WAX'
  > type s = { a: i32 };
  > #[export]
  > fn f() -> i64 {
  >     let up: &?any = ({s| a: 1 } : &?any);
  >     _ = up;
  >     let y = (5 : i64);
  >     (y + 2 : i64);
  > }
  > WAX
  $ wax ok.wax
  type s = { a: i32 };
  #[export]
  fn f() -> i64 {
      let up: &?any = ({s| a: 1 } : &?any);
      _ = up;
      let y = (5 : i64);
      (y + 2 : i64);
  }
  $ wax ok.wax -f wat
  (type $s (struct (field $a i32)))
  (func $f (export "f") (result i64)
    (local $up anyref) (local $y i64)
    (local.set $up (struct.new $s (i32.const 1)))
    (drop (local.get $up))
    (local.set $y (i64.const 5))
    (i64.add (local.get $y) (i64.const 2))
  )

An ascription asserts, never converts: a non-subtype operand is rejected (an
i32 is not an i64 — that widening is `as`'s job), and so is a downcast (a
&?any is not necessarily a &s — that runtime test is `as`'s job too):

  $ cat > bad.wax <<'WAX'
  > fn g(x: i32) -> i64 {
  >     (x : i64);
  > }
  > WAX
  $ wax check --error-format short bad.wax
  bad.wax:2:6: error: This expression has type 'i32' but is expected to have type 'i64'.
  [128]

  $ cat > down.wax <<'WAX'
  > type s = { a: i32 };
  > fn h(x: &?any) -> &?s {
  >     (x : &?s);
  > }
  > WAX
  $ wax check --error-format short down.wax
  down.wax:3:6: error: This expression has type '&?any' but is expected to have type '&?s'.
  [128]

An ascribed bare hole claims no pending value, at any type — reference or
numeric — and grounds the context instead (dead code only, like any hole).
The ternary keeps its own colon:

  $ cat > holes.wax <<'WAX'
  > #[export]
  > fn k(a: i32, b: i64, c: i64) -> i64 {
  >     let t = (a != 0 ? b : c);
  >     return (t : i64);
  >     _ = !(_ : &?extern);
  >     _ = (_ : i64) + 1;
  > }
  > WAX
  $ wax holes.wax -f wat
  (func $k (export "k")
    (param $a i32) (param $b i64) (param $c i64) (result i64)
    (local $t i64)
    (local.set $t
      (select (local.get $b) (local.get $c)
        (i32.ne (local.get $a) (i32.const 0))))
    (return (local.get $t))
    (drop (ref.is_null))
    (drop (i64.add (i64.const 1)))
  )

The value an ascribed hole stands for is still checked, as the ascribed type
picks the consumer's instruction: an f32 under '(_ : f64)' would otherwise
lower to an f32.demote_f64 of an f32, and a '&u' under '(_ : &s)' to a
struct.get of the wrong type (fuzz findings). A flexible literal takes the
ascribed type:

  $ cat > hole-value.wax <<'WAX'
  > fn f() -> f32 {
  >     (1.0 : f32);
  >     (_ : f64) as f32
  > }
  > type s = { f: i32 };
  > type u = { g: i64 };
  > fn g(x: &u) -> i32 {
  >     x;
  >     (_ : &s).f
  > }
  > fn h(x: &any) -> &any {
  >     x;
  >     (_ : &extern) as &any
  > }
  > WAX
  $ wax check --error-format short hole-value.wax
  hole-value.wax:3:6: error: This expression has type 'f32' but is expected to have type 'f64'.
  hole-value.wax:9:6: error: This expression has type '&u' but is expected to have type '&s'.
  hole-value.wax:13:6: error: This expression has type '&any' but is expected to have type '&extern'.
  [128]

A reference is checked up to nullability, and a bottom ascription not at all:
the decompiler states an instruction's non-null type over a nullable value,
and pins '(_ : &?none)' under a conditional annotation over a value of any
hierarchy. (Neither exception looks at the consumer, so a lie a consumer does
depend on, a nullable value returned as '(_ : &any)', still passes the check.)

  $ cat > hole-literal.wax <<'WAX'
  > fn f() -> f32 {
  >     1;
  >     (_ : f64) as f32
  > }
  > fn g(x: &?any) -> i32 {
  >     x;
  >     !(_ : &any)
  > }
  > fn h(x: &?extern) -> i32 {
  >     x;
  >     !(_ : &?none)
  > }
  > WAX
  $ wax hole-literal.wax -f wat
  (func $f (result f32) (f64.const 1) (f32.demote_f64))
  (func $g (param $x anyref) (result i32) (local.get $x) (ref.is_null))
  (func $h (param $x externref) (result i32) (local.get $x) (ref.is_null))
