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
  > fn i(x: &u) -> i32 {
  >     x;
  >     !(_ : &s)
  > }
  > fn j(x: &u) {
  >     x;
  >     _ = (_ : &s);
  > }
  > fn k(x: &u, y: &?eq) -> i32 {
  >     x;
  >     (_ : &s) == y
  > }
  > fn take(a: &any) {}
  > fn l(x: &u) {
  >     x;
  >     take((_ : &s));
  > }
  > WAX
  $ wax check --error-format short hole-value.wax
  hole-value.wax:3:6: error: This expression has type 'f32' but is expected to have type 'f64'.
  hole-value.wax:9:6: error: This expression has type '&u' but is expected to have type '&s'.
  hole-value.wax:13:6: error: This expression has type '&any' but is expected to have type '&extern'.
  hole-value.wax:17:7: error: This expression has type '&u' but is expected to have type '&s'.
  hole-value.wax:21:10: error: This expression has type '&u' but is expected to have type '&s'.
  hole-value.wax:25:6: error: This expression has type '&u' but is expected to have type '&s'.
  hole-value.wax:30:11: error: This expression has type '&u' but is expected to have type '&s'.
  [128]

A reference is further checked by what its consumer demands. Where the
ascribed type is passed on (a result, an argument, a binding, the stack, a
branch, a thrown value, a '?:' branch, a tuple), the value must fit it,
nullability included; a conversion to '&any' or '&extern' keeps the value's
nullability, whatever the ascription states; a cast needs the hierarchy of a
bottom ascription, and '==' an 'eq' reference under one:

  $ cat > hole-passed.wax <<'WAX'
  > fn f(x: &?any) -> &any {
  >     x;
  >     (_ : &any)
  > }
  > fn g(a: &any) {}
  > fn h(x: &?any) {
  >     x;
  >     g((_ : &any));
  > }
  > type s = { f: i32 };
  > fn k(x: &extern) -> &?s {
  >     x;
  >     (_ : &?none) as &?s
  > }
  > fn m(x: &?any) -> &any {
  >     'l: do &any {
  >         x;
  >         br 'l (_ : &any);
  >     }
  > }
  > tag e(&any);
  > fn n(x: &?any) {
  >     x;
  >     throw e((_ : &any));
  > }
  > fn o(x: &?any, y: &any, c: i32) -> &any {
  >     x;
  >     c ? (_ : &any) : y
  > }
  > fn p(x: &?any, c: i32) -> &any {
  >     'l: do &any {
  >         x;
  >         br_if 'l ((_ : &any), c);
  >         unreachable
  >     }
  > }
  > fn q(x: &?extern) -> &any {
  >     x;
  >     (_ : &extern) as &any
  > }
  > fn r(x: &?extern, y: &?eq) -> i32 {
  >     x;
  >     (_ : &?none) == y
  > }
  > WAX
  $ wax check --error-format short hole-passed.wax
  hole-passed.wax:3:6: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:8:8: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:13:6: error: This expression has type '&extern' but is expected to have type '&?none'.
  hole-passed.wax:18:16: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:24:14: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:28:10: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:33:20: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:39:5: error: This expression has type '&?any' but is expected to have type '&any'.
  hole-passed.wax:43:6: error: This expression has type '&?extern' but is expected to have type '&?none'.
  [128]

Elsewhere nullability is not compared, as an access, a call or a conversion
takes a nullable reference and the decompiler states its non-null type over
one; nor is a bottom ascription under '!', which the decompiler pins under a
conditional annotation over a value of any hierarchy:

  $ cat > hole-literal.wax <<'WAX'
  > fn f() -> f32 {
  >     1;
  >     (_ : f64) as f32
  > }
  > type s = { f: i32 };
  > fn g(x: &?s) -> i32 {
  >     x;
  >     _ = !(_ : &s);
  >     x;
  >     (_ : &s).f
  > }
  > fn h(x: &?extern) -> i32 {
  >     x;
  >     !(_ : &?none)
  > }
  > fn k(x: &?extern) -> &extern {
  >     x;
  >     (_ : &?noextern) as &extern
  > }
  > fn n(x: &?extern) {
  >     x;
  >     _ = (_ : &extern) as &any;
  > }
  > WAX
  $ wax hole-literal.wax -f wat
  (func $f (result f32) (f64.const 1) (f32.demote_f64))
  (type $s (struct (field $f i32)))
  (func $g (param $x (ref null $s)) (result i32)
    (local.get $x)
    (drop (ref.is_null))
    (local.get $x)
    (struct.get $s $f)
  )
  (func $h (param $x externref) (result i32) (local.get $x) (ref.is_null))
  (func $k (param $x externref) (result (ref extern))
    (local.get $x)
    (ref.cast (ref extern))
  )
  (func $n (param $x externref) (local.get $x) (drop (any.convert_extern)))

The decompiler pins a conversion source non-null over whatever the hole reads,
here a nullable value of a conditional alias type in dead code: the result is
then nullable, as the source's is, and the module round-trips (fuzz finding):

  $ cat > convert-pin.wat <<'WAT'
  > (@if $c
  >   (@then (@type $a externref))
  >   (@else (@type $a externref)))
  > (func $f (result i32 (@type $a)) (i32.const 0) (ref.null extern))
  > (func $g (result i32 anyref)
  >   (block $l
  >     (br $l)
  >     (call $f)
  >     (any.convert_extern)
  >     (nop)
  >     (return))
  >   (i32.const 0)
  >   (ref.null any))
  > WAT
  $ wax -i wat -f wax convert-pin.wat -o convert-pin.wax && grep 'as &any' convert-pin.wax
          (_ : &extern) as &any;
  $ wax -D c=true convert-pin.wax -f wat | grep -c any.convert_extern
  1
