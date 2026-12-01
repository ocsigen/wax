Three siblings of the smith-468 reconnection class (see
dead-code-isnull-reconnect.t), found by fuzz/backing-scan.sh's first run — each
a divergence between `effective_backing`'s model of the Wax re-parse and the
re-parse itself, in dead code, so the blast radius is round-trip fidelity, not
behaviour.

1. A cross-hierarchy convert's source pin must consult the backing scan. The
convert pins its absent operand (`(_ as &?extern)`) so the opcode survives a
bottom-sprung hole — but here an extern residual backs the hole: the printed
hole reconnects to it, so the pin would land on that real value and materialise
as a `ref.cast` the source never had. Left bare, the convert's own `as` surface
lowers over the reconnected value, one opcode, exactly the source:

  $ cat > cvt.wat <<'WAT'
  > (module
  >   (func
  >     unreachable
  >     ref.null none
  >     extern.convert_any
  >     atomic.fence
  >     any.convert_extern
  >     drop))
  > WAT
  $ wax -i wat -f wax --faithful cvt.wat
  fn f() {
      unreachable;
      (null : &?none) as &?extern;
      atomic::fence();
      _ = _ as &?any;
  }
  $ wax -i wat -f wax --faithful cvt.wat -o cvt.wax && wax cvt.wax -f wat | grep -coE 'ref.cast|ref.test' ; wax cvt.wax -f wat | grep -cE 'convert'
  0
  2

2. An all-numeric multi-value call residual is not a reference backing. The
expectation channel is single-valued, so nothing recorded that a two-i64 result
holds no reference; read as `Backing`, the dead `ref.is_null`'s hole was left
bare — and on the re-parse the pair was consumed by the earlier holes and the
bare `!_` re-defaulted to `i32.eqz`. Recording the first result of an
all-non-reference signature marks the node numeric for the scan, so the hole is
pinned and the opcode survives:

  $ cat > multi.wat <<'WAT'
  > (module
  >   (func $f2 (result i64 i64) (i64.const 1) (i64.const 2))
  >   (func (local $l i64)
  >     unreachable
  >     call $f2
  >     i64.add
  >     local.set $l
  >     ref.is_null
  >     drop))
  > WAT
  $ wax -i wat -f wax --faithful multi.wat -o multi.wax && wax multi.wax -f wat | grep -oE 'ref.is_null|i32.eqz'
  ref.is_null

3. A value `Stack.consume` already gave to a block-shaped consumer cancels
against that consumer's parameter claim. Here the block's `(param externref)`
takes the null; charging the parameter AGAIN made the claim eat the extern
residual below it, and the scan pinned the `ref.is_null` hole `(_ as &?any)`
over the very extern it in fact reconnects to — an `any.convert_extern` the
source never had:

  $ cat > consumed.wat <<'WAT'
  > (module
  >   (func
  >     unreachable
  >     ref.null none
  >     extern.convert_any
  >     ref.null extern
  >     block (param externref)
  >     drop
  >     end
  >     ref.is_null
  >     drop))
  > WAT
  $ wax -i wat -f wax --faithful consumed.wat -o consumed.wax && wax consumed.wax -f wat | grep -oE 'ref.is_null|i32.eqz|any.convert_extern|extern.convert_any'
  extern.convert_any
  ref.is_null

4. A REFERENCE-carrying multi-value residual, unlike the all-numeric one above,
can be exactly what the convert's hole reconnects to — reconnection is
type-directed, so the hole under `as &?any` takes the extern out of the pair.
The expectation channel is single-valued, so the node cannot say so itself;
`ctx.multi_ref_results` remembers the reference hierarchies of a multi-value
signature at each call emission (and a `call_ref`/`call_indirect` callee cast
names its type), and the convert stays bare over a source-hierarchy match
instead of pinning — pinned, the pin landed on the reconnected extern and
materialised as a `ref.cast` the source never had:

  $ cat > mref.wat <<'WAT'
  > (module
  >   (func $f3 (result i64 externref)
  >     (i64.const 1) (ref.null extern))
  >   (func
  >     unreachable
  >     call $f3
  >     atomic.fence
  >     any.convert_extern
  >     drop
  >     drop))
  > WAT
  $ wax -i wat -f wax --faithful mref.wat -o mref.wax && wax mref.wax -f wat | grep -oE 'ref.cast|any.convert_extern|extern.convert_any'
  any.convert_extern

5. A forwarding `br_on_null` residual reached THROUGH an interposed
`ref.as_non_null`. The residual (label value + fall-through non-null ref,
arity 2) cannot be split, so `ref.as_non_null`'s pop reads a fresh hole and
leaves `NonNull (hole)` on top; the following convert's source pin must still
ground the residual's tested ref — `pin_forwarding_source` runs after the
convert's own pop, so the interposed hole-valued tree is out of the way and
the pin lands where the inner hole reconnects. Pinning the fresh hole instead
captured the any-hierarchy forwarded ref and materialised an
`extern.convert_any` the source never had:

  $ cat > fwd.wat <<'WAT'
  > (module
  >   (func
  >     (block $b (result anyref)
  >       unreachable
  >       atomic.fence
  >       br_on_null $b
  >       ref.as_non_null
  >       any.convert_extern
  >       unreachable)
  >     drop))
  > WAT
  $ wax -i wat -f wax --faithful fwd.wat -o fwd.wax && wax fwd.wax -f wat --unfold | grep -oE 'br_on_null|ref.as_non_null|any.convert_extern|extern.convert_any'
  br_on_null
  ref.as_non_null
  any.convert_extern

6. An ADAPTIVE-null backing, where leaving the convert's hole bare loses the
opcode. Exactly one null type is shed on the way out — `&?any`, the type a
bare `null` re-parses to — so the typer prunes that annotation from a
standalone leftover and the printed `null` ADAPTS to whatever is ascribed to
it next. The convert's own `as` surface then types that null instead of
converting it (`null as &?extern` is `ref.null extern`) and the
`extern.convert_any` vanished. The hole keeps the source type as an
ASCRIPTION — which lowers to nothing, where the source CAST would survive
`--faithful` as a `ref.cast` over the reconnected value:

  $ cat > anull.wat <<'WAT'
  > (module
  >   (func (export "f") (result externref)
  >     ref.null any
  >     block
  >     end
  >     extern.convert_any))
  > WAT
  $ wax -i wat -f wax --faithful anull.wat -o anull.wax && grep ':' anull.wax
      (_ : &?any) as &?extern;
  $ wax anull.wax -f wat | grep -coE 'extern.convert_any'; wax anull.wax -f wat | grep -c 'ref.cast'
  1
  0
  [1]
