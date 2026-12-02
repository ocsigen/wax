In dead code (after `unreachable`) a numeric binop/select pops holes off an empty
stack. Those holes must keep the opcode's width across a Wasm->Wax->Wasm round
trip: without a pin they re-parse as the i32 default, so `i64.add` would come back
as `i32.add`. `from_wasm` pins exactly one anchor-free hole (or, for a comparison
/ typed select, one arm) with the opcode's scalar type, but only when needed. A
non-i32 width is pinned as `(_ as t)`; i32 is the re-parse default, so it gets no
pin (no noise); an anchor operand (a local, a call result) fixes the width by
itself, so its fellow holes stay bare; and a flexible literal (`i64.const 5`) is
grounded by the single pin, not pinned itself.

The same drift hits two reference-surface instructions that share a Wax surface
with a numeric op: `ref.eq` (the `==` surface) would re-default to `i32.eq` and
`ref.is_null` (the `!` surface) to `i32.eqz` — an opcode-*family* change, not a
width drift, that the numeric `as t` pin cannot spell. Those are pinned with a
nullable ref cast instead: `(_ as &?eq)` for `ref.eq`, `(_ as &?any)` for
`ref.is_null`. As with the numeric pins, an anchored ref operand grounds its
fellow hole, so a present operand leaves the hole bare.

  $ cat > m.wat <<'WAT'
  > (module
  >   (func $i32_add unreachable i32.add drop)
  >   (func $i64_add unreachable i64.add drop)
  >   (func $f32_add unreachable f32.add drop)
  >   (func $f64_add unreachable f64.add drop)
  >   (func $i64_shr unreachable i64.shr_u drop)
  >   (func $i32_shl unreachable i32.shl drop)
  >   (func $i64_cmp unreachable i64.lt_s drop)
  >   (func $f64_cmp unreachable f64.gt drop)
  >   (func $i32_cmp unreachable i32.eq drop)
  >   (func $lit_flex unreachable i64.const 5 i64.add drop)
  >   (func $anchor (param i64) unreachable local.get 0 i64.add drop)
  >   (func $sel_i64 (result i64) unreachable (select (result i64)))
  >   (func $sel_f32 (result f32) unreachable (select (result f32)))
  >   (func $sel_i32 (result i32) unreachable (select (result i32)))
  >   (func $ref_eq unreachable ref.eq drop)
  >   (func $ref_is_null unreachable ref.is_null drop)
  >   (func $ref_eq_eqz unreachable ref.eq i32.eqz drop)
  >   (func $ref_eq_anchor (param eqref eqref) unreachable local.get 0 ref.eq drop))
  > WAT

The Wax carries a width pin only where re-parse would otherwise lose it (never on
an i32 op or an anchored operand):

  $ wax -i wat -f wax m.wat
  fn i32_add() {
      unreachable;
      _ = _ + _;
  }
  fn i64_add() {
      unreachable;
      _ = (_ + _ : i64);
  }
  fn f32_add() {
      unreachable;
      _ = (_ + _ : f32);
  }
  fn f64_add() {
      unreachable;
      _ = (_ + _ : f64);
  }
  fn i64_shr() {
      unreachable;
      _ = (_ >>u _ : i64);
  }
  fn i32_shl() {
      unreachable;
      _ = _ << _;
  }
  fn i64_cmp() {
      unreachable;
      _ = _ as i64 <s _;
  }
  fn f64_cmp() {
      unreachable;
      _ = _ as f64 > _;
  }
  fn i32_cmp() {
      unreachable;
      _ = _ == _;
  }
  fn lit_flex() {
      unreachable;
      _ = (_ + 5 : i64);
  }
  fn anchor(x: i64) {
      unreachable;
      _ = _ + x;
  }
  fn sel_i64() -> i64 {
      unreachable;
      _ ? _ as i64 : _;
  }
  fn sel_f32() -> f32 {
      unreachable;
      _ ? _ as f32 : _;
  }
  fn sel_i32() -> i32 {
      unreachable;
      _ ? _ : _;
  }
  fn ref_eq() {
      unreachable;
      _ = _ as &?eq == _;
  }
  fn ref_is_null() {
      unreachable;
      _ = !(_ as &?any);
  }
  fn ref_eq_eqz() {
      unreachable;
      _ = _ as &?eq != _;
  }
  fn ref_eq_anchor(x: &?eq, &?eq) {
      unreachable;
      _ = _ == x;
  }

Round-tripping back to Wasm recovers every opcode at its original width:

  $ wax -i wat -f wax m.wat -o m.wax && wax -i wax -f wat m.wax
  (func $i32_add (unreachable) (drop (i32.add)))
  (func $i64_add (unreachable) (drop (i64.add)))
  (func $f32_add (unreachable) (drop (f32.add)))
  (func $f64_add (unreachable) (drop (f64.add)))
  (func $i64_shr (unreachable) (drop (i64.shr_u)))
  (func $i32_shl (unreachable) (drop (i32.shl)))
  (func $i64_cmp (unreachable) (drop (i64.lt_s)))
  (func $f64_cmp (unreachable) (drop (f64.gt)))
  (func $i32_cmp (unreachable) (drop (i32.eq)))
  (func $lit_flex (unreachable) (drop (i64.add (i64.const 5))))
  (func $anchor (param $x i64) (unreachable) (drop (i64.add (local.get $x))))
  (func $sel_i64 (result i64) (unreachable) (select))
  (func $sel_f32 (result f32) (unreachable) (select))
  (func $sel_i32 (result i32) (unreachable) (select))
  (func $ref_eq (unreachable) (drop (ref.eq)))
  (func $ref_is_null (unreachable) (drop (ref.is_null)))
  (func $ref_eq_eqz (unreachable) (drop (i32.eqz (ref.eq))))
  (func $ref_eq_anchor (param $x eqref) (param eqref)
    (unreachable)
    (drop (ref.eq (local.get $x)))
  )

A dead width-changing conversion (`wrap`/`extend`/`demote`/`promote`) has a hole
operand whose source width the surface `as` cannot recover, so a bare `_` would
drop the instruction entirely. `from_wasm` pins the source with a typed hole so
the conversion survives: `(_ as i64) as i32` re-emits the `wrap`, `(_ as i32) as
i64_s` the `extend_i32_s`, and so on.

  $ cat > c.wat <<'WAT'
  > (module
  >   (func $wrap unreachable i32.wrap_i64 drop)
  >   (func $ext_s unreachable i64.extend_i32_s drop)
  >   (func $ext_u unreachable i64.extend_i32_u drop)
  >   (func $demote unreachable f32.demote_f64 drop)
  >   (func $promote unreachable f64.promote_f32 drop))
  > WAT
  $ wax -i wat -f wax c.wat
  fn wrap() {
      unreachable;
      _ = _ as i64 as i32;
  }
  fn ext_s() {
      unreachable;
      _ = _ as i32 as i64_s;
  }
  fn ext_u() {
      unreachable;
      _ = _ as i32 as i64_u;
  }
  fn demote() {
      unreachable;
      _ = _ as f64 as f32;
  }
  fn promote() {
      unreachable;
      _ = _ as f32 as f64;
  }

Round-tripping recovers each conversion at its original width:

  $ wax -i wat -f wax c.wat | wax -i wax -f wat
  (func $wrap (unreachable) (drop (i32.wrap_i64)))
  (func $ext_s (unreachable) (drop (i64.extend_i32_s)))
  (func $ext_u (unreachable) (drop (i64.extend_i32_u)))
  (func $demote (unreachable) (drop (f32.demote_f64)))
  (func $promote (unreachable) (drop (f64.promote_f32)))

A dead constant keeps its declared width too (covered by the constant pin), so a
dead `i64.const` feeding a width-sensitive op does not narrow:

  $ printf '(module (func unreachable i64.const 4096 i64.const 40 i64.shr_u drop))' > s.wat
  $ wax -i wat -f wax s.wat | wax -i wax -f wat | grep -oE 'i64.shr_u'
  i64.shr_u
