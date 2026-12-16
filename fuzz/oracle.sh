#!/usr/bin/env bash
#
# oracle.sh <input-file> [expected-validity]
#
# Run every applicable correctness oracle on a single input file and print one
# FINDING line per problem to stdout. This is the unit the fuzzer drives: a
# corpus runner, a mutator, or wasm-smith all just produce a file and call this.
#
# expected-validity (optional): valid | invalid | unknown (default unknown).
#   valid   — the module is known to be a valid wasm module (e.g. from the spec
#             suite). A clean rejection by wax is then a FALSE-REJECT finding.
#   invalid — known invalid. wax accepting it (and emitting a binary the
#             reference accepts) is a FALSE-ACCEPT finding.
#   unknown — only crashes, idempotence, and round-trip equivalence are checked.
#
# Oracles, none of which need a golden file (so they work on generated input):
#   1. Crash      — no pipeline may exit other than 0 (ok) or 128 (clean error).
#   2. Diff-valid — a binary wax emits must be accepted by `wasm-tools validate`
#                   (a false accept means wax produces invalid wasm).
#   2b. Diag-shape — a rejection never reports the same diagnostic line twice
#                   (location + message duplicates = two passes both reported
#                   one broken reference).
#   3b. Text-valid — the WAT *text* wax emits (via `--desugar`) must validate too;
#                   the printer is a separate path from the binary encoder, so
#                   valid-binary-but-invalid-text is a real bug.
#   3. Validity   — wax's accept/reject verdict matches the known ground truth.
#   4. Idempotence— format(format(x)) == format(x), textually.
#   5. Round-trip — x -> wasm  and  x -> wax -> wasm  must be semantically equal
#                   (canonicalised with `wasm-tools print`). Tests the whole
#                   decompile+recompile path's fidelity.
#   6. Wax round-trip — for a wax input, wax -> wasm -> wax -> wasm must still
#                   validate (the dual of 5: tests both directions compose); and
#                   when both binaries validate, their LOAD-BEARING structure
#                   (masked ref.null heaptypes, local widths, const widths) must
#                   match — a diff is the silent type-drift flavor of a dropped
#                   annotation (STRUCT_DRIFT).
#   7. Under-reject — if `check` accepts a text module, converting it to another
#                   format must not then reject it (a typer too lenient for what
#                   lowering requires).
#   7b. Binary validation parity — the binary and text validators must agree: a
#                   binary `check` accepts must not be rejected when re-validated
#                   as its own WAT rendering (a binary validator too lenient).
#   8. Lint parity — the same program's wax and wat forms must raise the same set
#                   of warnings (minus the intentionally one-sided lints).

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

IN="${1:?usage: oracle.sh <input-file> [valid|invalid|unknown]}"
EXPECT="${2:-unknown}"
FMT="$(fmt_of "$IN")"
[ -n "$FMT" ] || { echo "oracle.sh: unknown extension: $IN" >&2; exit 2; }

WORK="$(mktemp -d)"
ERRLOG="$WORK/err"
trap 'rm -rf "$WORK"' EXIT

repro() { echo "$WAX $*"; }

# A wasm-tools rejection ($1 = its .err file) that is a KNOWN wax-ahead-of-tool
# divergence, not a wax bug, so every arm that validates wax output (or a text
# input) with the reference must ignore it: [cont.new] in a constant position,
# which wax treats as constant per the still-open stack-switching PR #148 (no
# released wasm-tools accepts it yet). Drop this once the PR merges and the
# pinned wasm-tools catches up.
wt_ahead_divergence() {
  grep -q "non-constant operator: visit_cont_new" "$1" 2>/dev/null
}

# The converse asymmetry, on WAT text: wasm-tools does not implement the
# compilation-hints convention, so it skips a `(@metadata.code.…)` annotation
# whole without reading its contents (verified: it accepts
# `(@metadata.code.call_targets (target hello world nonsense))`). wax DOES parse
# them — it round-trips the hints through the custom section — so a wax rejection
# whose diagnostics all point inside such an annotation is UN-ADJUDICATED by the
# reference, not a divergence. The WAT mutator hits this whenever it corrupts a
# hint's payload, e.g. turning a `(target 1 0.73)` function index into the hex
# float `0x1p1000000` (which is no `index`; see [call_targets_payload] in
# src/lib-wasm/parser.mly). Detected positionally rather than by message, so it
# stays scoped to the annotation and any rejection elsewhere in the module still
# reports: every located ERROR line (the warnings do not make the verdict) must
# fall on a source line that opens a `(@metadata.code.…)` annotation. $1 = the
# input WAT.
wt_unparsed_annotation() {
  grep -q '(@metadata\.code\.' "$1" 2>/dev/null || return 1
  local lines line
  lines="$(NO_COLOR=1 timeout -k 5 "$TIMEOUT" "$WAX" check -s --error-format short "$1" \
    2>&1 >/dev/null | sed -nE 's/^[^ ]+:([0-9]+):[0-9]+: error: .*/\1/p' | sort -u)"
  [ -n "$lines" ] || return 1
  for line in $lines; do
    sed -n "${line}p" "$1" | grep -q '(@metadata\.code\.' || return 1
  done
}

# Count-per-opcode histogram of the *width-sensitive* numeric operators in a
# module — integer div/rem, the shifts (shl/shr), the (non-saturating)
# float->int truncations, and the ORDERED comparisons (lt/gt/le/ge, with
# signage). Their WIDTH is load-bearing and NOT carried by the Wax surface at
# every consumer: a dropped/unpinned i64 tree that narrows to i32 turns a nonzero
# divisor into 0 (a divide-by-zero trap), a shift count masks to the wrong
# modulus (4096 >>u 40 is 0 as i64, 16 as i32), a trunc whose source float width
# narrows changes which inputs trap / the value it produces, and an ordered
# comparison that re-defaults from f32 to i32 compares the wrong bits. This is the
# width-eraser class (ROADMAP.md §1), invisible to every validity oracle (both
# sides validate; only execution sees it). No legitimate round-trip rewrite
# touches these families' WIDTH: cast fusion only moves extend/wrap/reinterpret;
# div/rem/shift/ordered-comparison lower straight through; a truncation's source
# is pinned in from_wasm. The int->float CONVERSIONS ([fN.convert_iN_s/u]) join
# the set: from_wasm now pins a convert's integer source on the default path (not
# just --faithful), so they hold full width across a round trip (sweep-clean over
# the corpus and a wasm-smith campaign). The width-named float METHODS
# ([fN.sqrt/abs/ceil/floor/trunc/nearest]) join it too: the block-arity gap that
# once narrowed one whose result was stranded past a block and then demoted (the
# [f64.trunc] -> [f32.trunc] drift) is fixed — [Stack.run] now pins an excess
# leftover below a block's own results — so they hold full width across a round
# trip. [fN.neg] is still excluded (the neg-of-literal fold shuffles it into a
# negated constant, changing its opcode count). So any change is a bug — verified
# false-positive-free over the corpus + a wasm-smith campaign (0 findings; fires
# on a neutered wax).
#
# Dead code is counted too. from_wasm now pins an anchor-free hole at every
# width-sensitive consumer (binops, comparisons, typed numeric selects) with the
# opcode type ([(_ as i64) + _]), so a width op on the polymorphic dead-code
# stack no longer re-defaults to i32 across a round-trip. It used to be exempt —
# a reachability tracker (now removed) skipped everything after a terminator —
# because before that pin those dead holes drifted; wasm-smith routinely places
# div/rem/trunc in dead code (which the curated corpus never did), so the
# exemption was load-bearing then and is not now.
#
# The EQUALITY comparisons ([eq]/[ne]) are counted too, bucketed as [eq_ne] per
# width (both [i32.eq] and [i32.ne] normalize to one [i32.eq_ne] token): the
# [!(a==b)]->[a!=b] recovery legitimately swaps [i32.eqz (t.eq a b)] for [t.ne],
# so an [eq]<->[ne] shuffle at the same width must cancel — while a genuine
# [i32.eq] vs [i64.eq] width drift still shows. [ref.eq] itself carries no width
# and is not matched ([\.eq\b] does not match [eqz]); it no longer drifts into a
# counted [i32.eq], because from_wasm now pins its dead-code holes with a ref
# cast ([(_ as &?eq)]), as it does [ref.is_null] ([(_ as &?any)]) — the
# reference-surface analogues of the numeric width pins.
#
# Deliberately EXCLUDED: [eqz] and [i32.wrap_i64]. Their width is also erased and
# mostly fixed in from_wasm, but a count is not histogram-clean:
#   * [eqz] is consumed by the [!(a==b)]->[a!=b] recovery above ([i32.eqz (t.eq)]
#     -> [t.ne]), which trades an [eqz] for a comparison; it also shares the Wax
#     [!] surface with [ref.is_null].
#   * [wrap] is legitimately folded away against an [extend] ([i32.wrap_i64
#     (i64.extend_i32_u x)] = x).
# Those consumers are covered by the deterministic [fuzz/drop-width.sh] sweep
# instead, which controls the operand shape.
#
# Returns non-zero (so the caller skips the check) if the reference cannot print
# the argument — then there is no trustworthy ground truth to compare against.
width_op_histogram() {
  local txt
  txt="$("$WASM_TOOLS" print "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$txt" \
    | grep -oE 'i(32|64)\.(div|rem|shr)_[su]|i(32|64)\.shl\b|i(32|64)\.trunc_f(32|64)_[su]\b|i(32|64)\.(lt|gt|le|ge)_[su]|f(32|64)\.(lt|gt|le|ge)\b|i(32|64)\.(eq|ne)\b|f(32|64)\.convert_i(32|64)_[su]\b|f(32|64)\.(sqrt|abs|ceil|floor|trunc|nearest)\b' \
    | sed -E 's/\.(eq|ne)$/.eq_ne/' \
    | sort | uniq -c
}

# Structural opcode-token sequence of a binary's instructions, for the FAITHDRIFT
# leg (oracle 5b): the instruction stream in source order, one opcode per line,
# immediates stripped, then normalised so that only the SHAPE of the stream —
# which opcodes appear, in what order and count — is compared, not their operand
# widths or the compiler-inserted casts. It is the assertion behind [--faithful]:
# that mode turns off the stream-reshaping recoveries, so a faithful round-trip
# must reproduce this structural sequence exactly. In particular it pins the two
# recoveries [--faithful] reliably disables: [t.eq; i32.eqz] stays a separate
# [eqz] (not fused to [t.ne]), and a flat [br_on_cast_fail] chain stays
# [br_on_cast_fail] (not recovered to the [br_on_cast] ladder) — distinct opcode
# tokens a regression would immediately perturb.
#
# DEAD CODE is NOT skipped: the leftover- and dead-width pins (from_wasm's
# [Stack.run] and the typed-hole conversion pins) and the convert/extend32_s
# source pins make a dead width op, constant and conversion round-trip
# structurally, so comparing dead code catches regressions in those. The residual
# normalisations below are the SHORT, user-confirmed list of genuinely unavoidable
# spellings — shared surfaces the decompiler cannot disambiguate, and a
# best-effort cast (each applied identically to BOTH sides, each value-inert and
# NOT one of the transformations [--faithful] gates — see the residual-divergence
# list in docs/src/correspondence/round_trip.md). Every one is DOCUMENTED, not
# silent, and each was proven load-bearing by a corpus sweep (dropping it fires
# false drift). The formerly-normalised drifts (the cast-family drop beyond
# [ref.cast], [ref.is_null]->[i32.eqz], constant/atomic width erasure) were all
# FIXED in from_wasm and are no longer normalised — those ops now round-trip and
# are compared, live and dead alike.
#
#  (a) Only [ref.cast] is dropped. The decompiler inserts type-pin casts (a member
#      receiver, a [call_ref] callee) that are indistinguishable from a source
#      [ref.cast] without provenance, so [--faithful]'s cast fidelity is
#      best-effort (it keeps non-null redundant up-casts, prunes the nullable pins)
#      and is demonstrated by faithful.t rather than asserted here. Every other
#      reference op is a genuine COMPUTATION and is compared, including the
#      custom-descriptors [ref.cast_desc_eq] (the typer never drops a [CastDesc] as
#      redundant — its [Cast] arm always re-emits one — and from_wasm's
#      [pin_descriptor]/[pin_descriptor_reftype] pin its dead-code descriptor and
#      value holes): [ref.test]/[ref.i31]/[i31.get_s/u]/[extern.convert_any]/
#      [any.convert_extern] (from_wasm pins their dead-code holes with the
#      operation's operand type) and [ref.is_null] (from_wasm pins its dead
#      select-of-holes operand and any bottom-sprung hole [(_ as &?any)] —
#      [Stack.effective_backing] sees THROUGH interposed zero-value statements
#      like a [br_if] whose condition consumed the value above it, so a hole that
#      springs from the polymorphic bottom is recognised even when a dead
#      statement hides the sentinel).
#
#  (b) Two recompiler-peephole FUSIONS are folded to their fused opcode:
#      [i64.extend32_s] ([wrap_i64 ; extend_i32_s], a true shared spelling with no
#      dedicated Wax form) and the direct-call recovery ([ref.func ;
#      (return_)call_ref] -> [(return_)call], the call family — call/call_indirect
#      desugar through [call_ref] and a shape that cannot re-fuse falls back to the
#      desugared form). Both live in [to_wasm], shared with hand-written Wax, so
#      the decompiler cannot avoid them. Also the float-literal negation fold
#      ([fN.const ; fN.neg] -> the negated literal) and the empty-[else] elision.
#      The narrow-load-then-widen fusion is NOT normalised: the decompiler renders
#      a fused [iN.loadN_S] as a single cast (re-fuses) and only a genuine
#      [iN.load ; extend] pair as two casts (re-lowers to the pair); the two
#      exceptions are the shared spelling [m.load32(x) as i64_S], which a single
#      cast cannot separate, so [i32.load ; i64.extend_i32_S] -> [i64.load32_S] and
#      its atomic analogue [i32.atomic.load ; i64.extend_i32_u] ->
#      [i64.atomic.load32_u] are folded above.
opcode_sequence() {
  local txt
  txt="$("$WASM_TOOLS" print "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$txt" \
    | awk '
        # Reachability walk. Dead code IS emitted (its widths, constants and
        # conversions now round-trip via the from_wasm pins). Only [ref.cast] is
        # dropped: the decompiler inserts type-pin casts (a member receiver, a
        # [call_ref] callee) indistinguishable from a source [ref.cast] without
        # provenance, so cast fidelity is best-effort. Every OTHER reference op is
        # a genuine computation that must round-trip and is compared:
        # [ref.test]/[ref.i31]/[i31.get_s/u]/[extern.convert_any]/
        # [any.convert_extern]/[ref.cast_desc_eq] (from_wasm pins their dead-code
        # holes) and [ref.is_null] (distinct from [i32.eqz] on both live and dead
        # paths). No reachability walk is needed any more: dead code is emitted and
        # compared like live code, so this just emits each body line first token
        # (immediates already stripped) minus [ref.cast].
        BEGIN { infunc = 0 }
        function is_cast(t) {
          return (t == "ref.cast")
        }
        {
          line = $0
          if (line ~ /^[[:space:]]*\(func[ )]/) { infunc=1; next }
          if (line ~ /^[[:space:]]*\(/) next
          if (line ~ /^[[:space:]]*\)[[:space:]]*$/) { infunc = 0; next }
          if (!infunc || line ~ /^[[:space:]]*$/) next
          sub(/^[[:space:]]+/, "", line)
          tok = line; sub(/[[:space:]].*/, "", tok)
          if (!is_cast(tok)) print tok
        }' \
    | awk '
        # (c) fold the shared-spelling fusions and literal folds. Constant and
        # atomic operand widths are NO LONGER erased: a dead/leftover constant is
        # pinned by [Stack.run] and the conversion holes, and a narrow atomic
        # store/rmw re-resolves its i32/i64 form from its now-pinned value operand,
        # so both round-trip at full width and a genuine width drift fires.
        {
          tok = $0
          if (have) {
            # i64.extend32_s: wrap_i64 ; extend_i32_s (shared spelling)
            if (prev == "i32.wrap_i64" && tok == "i64.extend_i32_s") {
              prev = "i64.extend32_s"; next
            }
            # load32-then-widen: i32.load ; i64.extend_i32_S -> i64.load32_S. A
            # shared spelling the narrow-load fix cannot separate: [i32.load]
            # renders as [m.load32] with no inner cast, so [m.load32(x) as i64_S]
            # is indistinguishable from the genuinely fused [i64.load32_S] (the
            # 8/16-bit forms DO separate, via the two-cast spelling, so they are
            # not folded).
            if (prev == "i32.load" && tok ~ /^i64\.extend_i32_[su]$/) {
              prev = "i64.load32_" substr(tok, length(tok), 1); next
            }
            # the atomic analogue: i32.atomic.load ; i64.extend_i32_u ->
            # i64.atomic.load32_u. Same shared spelling ([m.atomic_load32(x) as
            # i64_u]); only the zero-extending [_u] form exists as a fused atomic
            # load32, so a trailing [_s] stays the honest two-cast pair (as for the
            # 8/16-bit forms) and is not folded.
            if (prev == "i32.atomic.load" && tok == "i64.extend_i32_u") {
              prev = "i64.atomic.load32_u"; next
            }
            # call family: ref.func ; (return_)call_ref -> (return_)call, and
            # table.get ; (return_)call_ref -> (return_)call_indirect. call and
            # call_indirect desugar through ref.func/table.get + call_ref; a
            # dead/degenerate shape that cannot re-fuse falls back to the desugared
            # form (and vice versa), so the two spellings are folded together.
            if (prev == "ref.func" && tok == "call_ref") { prev = "call"; next }
            if (prev == "ref.func" && tok == "return_call_ref") { prev = "return_call"; next }
            if (prev == "table.get" && tok == "call_ref") { prev = "call_indirect"; next }
            if (prev == "table.get" && tok == "return_call_ref") { prev = "return_call_indirect"; next }
            # float negation of a literal folds into the literal
            if ((tok == "f32.neg" || tok == "f64.neg") && prev ~ /^f(32|64)\.const$/) { next }
            # empty else branch is elided
            if (prev == "else" && tok == "end") { prev = tok; next }
          }
          if (have) print prev
          prev = tok; have = 1
        }
        END { if (have) print prev }'
}

# Sorted bag of the LOAD-BEARING structural tokens of a binary, for the oracle-6
# structural compare (below). rt1 and rt2 there both come from wax's own encoder
# one decompile apart, so — unlike oracle 5, where local reordering and type
# renumbering make a textual compare useless — their structure should match. A
# diff is the SILENT type-drift flavor of the dropped-annotation bug
# (IF-KEEP-BOOL.md): a decompile+recompile that still validates but changed the
# module's types (a `ref.null $t` that re-inferred to `ref.null none`, an unused
# i64 local retyped i32).
#
# The name section is stripped first (`strip --all`), since wax legitimately
# rewrites it; concrete type indices are then masked (`ref.null 5` -> `ref.null
# #`, and every `(local (ref …))`/shorthand-ref -> `REF`) so the residual
# type-dedup/renumber churn — the dominant benign diff — cancels, while the
# drift signal survives: `ref.null #` still differs from the abstract `ref.null
# none`, and a `(local i64)` from a `(local i32)`. A benign nullability
# tightening on a local (`(ref null $t)` -> `(ref $t)`, both masked to REF) is
# deliberately not flagged. TYPE-SECTION entries are excluded: dedup/renumber/
# minting churn there is pure noise, and the same drift shows through the
# masked local/ref.null/const tokens where it is actually reachable. Measured
# false-positive-free over the wax corpus + authorial seeds (0 diffs / 428
# both-valid round-trips); fires on the nested-null repro. Returns non-zero (so
# the caller skips) if the reference cannot strip/print the argument.
roundtrip_struct_bag() {
  local s="$WORK/rt_strip.wasm"
  "$WASM_TOOLS" strip --all "$1" -o "$s" 2>/dev/null || return 1
  "$WASM_TOOLS" print "$s" 2>/dev/null | awk '
      { line = $0; gsub(/\(;[^)]*;\)/, "", line) }
      # local declarations: mask reference types (index + nullability), keep
      # primitive widths (i32/i64/f32/f64/v128) literal. One token is emitted per
      # local (not per declaration line) so the outer sort bags them: wax does not
      # preserve local order (a decompile+recompile freely permutes them, and
      # rewrites every use to match), so a permutation is semantically inert and
      # must not read as drift — while a WIDTH change (i64 -> i32) still shows as a
      # differing multiset. A grouping change ((local i32 i32) vs two lines) also
      # cancels for the same reason.
      #
      # Reference types are masked to REF (both the explicit ref-paren form and
      # every <x>ref shorthand): the wax decompiler legitimately re-infers a
      # more-precise (narrower) reference type on a round trip — a nullable
      # exnref whose only value is a caught non-null ref-exn, say — and such
      # narrowing is behavior-inert whenever the result still validates (which
      # this check requires), exactly as it is for funcref/anyref. The catch-all
      # [A-Za-z0-9_]*ref masks EVERY shorthand uniformly (no primitive width
      # contains "ref"), so the explicit and shorthand spellings of one type
      # (nullfuncref vs the ref-null-nofunc paren form, exnref vs ref-null-exn)
      # collapse to the same token. A per-name list missed the exn/cont
      # hierarchies and mis-masked the null-prefixed bottoms.
      line ~ /^[[:space:]]*\(local[[:space:])]/ {
        t = line
        gsub(/\(ref[^)]*\)/, "REF", t)
        gsub(/[A-Za-z0-9_]*ref/, "REF", t)
        sub(/^[[:space:]]*\(local/, "", t); gsub(/\)/, "", t)
        n = split(t, toks, /[[:space:]]+/)
        for (k = 1; k <= n; k++) if (toks[k] != "") print "LOCAL " toks[k]
      }
      # ref.null operands: mask a concrete type index to #, keep the abstract
      # heaptype keyword (none/any/func/…) — the drift is concrete<->abstract.
      { s2 = line
        while (match(s2, /ref\.null [A-Za-z0-9_]+/)) {
          op = substr(s2, RSTART, RLENGTH); sub(/ref\.null /, "", op)
          if (op ~ /^[0-9]+$/) op = "#"
          print "REFNULL " op
          s2 = substr(s2, RSTART + RLENGTH)
        }
      }
      # numeric const opcode WIDTHS (i64.const vs i32.const is load-bearing).
      { s3 = line
        while (match(s3, /(i32|i64|f32|f64)\.const/)) {
          op = substr(s3, RSTART, RLENGTH); sub(/\.const/, "", op)
          print "CONST " op
          s3 = substr(s3, RSTART + RLENGTH)
        }
      }' \
    | sort
}

# ---- 1. Crash sweep: convert to every target format, with and without -v. ----
# Pure conversion must never crash regardless of validity; validation (-v) adds
# the typing/well-formedness paths.
for v in "" "-v"; do
  for out in wat wax wasm; do
    args=(-i "$FMT" -f "$out" $v "$IN" -o "$WORK/out.$out")
    r="$(classify_wax "${args[@]}")"
    case "$r" in
      crash:*)
        finding CRASH HIGH "$IN" "${r#crash:} on ${FMT}->${out}${v:+ (validate)}" \
          "$(repro "${args[@]}")"
        ;;
    esac
  done
done

# Fold/unfold are wat-output-only rewrites (there is no folding on wax output).
# They run on unvalidated (wat->wat) and trusted (wasm->wat) input, so the
# folding pass has its own crash class — see INVARIANTS.md. Sweep both modes so
# it stays covered.
for fold in --fold --unfold; do
  args=(-i "$FMT" -f wat "$fold" "$IN" -o "$WORK/out.wat")
  r="$(classify_wax "${args[@]}")"
  case "$r" in
    crash:*)
      finding CRASH HIGH "$IN" "${r#crash:} on ${FMT}->wat ($fold)" \
        "$(repro "${args[@]}")"
      ;;
  esac
done

# Other wiring paths the convert sweep above does not touch, each its own code
# path: the `format` subcommand (a separate entry point in main.ml), strict
# validation (-s), and warnings-as-errors (-W all=error, exercising the
# diagnostic machinery). Crash-only checks — the verdict may legitimately be a
# clean rejection, only a crash is a finding.
# (`format` writes to stdout, which classify_wax discards — it has no -o flag.)
paths=("format -f $FMT $IN"
       "check -s $IN"
       "-i $FMT -f wasm -W all=error $IN -o $WORK/warn.wasm")
for p in "${paths[@]}"; do
  read -ra args <<<"$p"
  r="$(classify_wax "${args[@]}")"
  case "$r" in
    crash:*)
      finding CRASH HIGH "$IN" "${r#crash:} on: wax $p" "$(repro "${args[@]}")"
      ;;
  esac
done

# ---- 2. Validator correctness: `wax check` vs the ground truth. ----
# `wax check` is the dedicated validation path (type-check Wax / well-formedness
# Wasm); it returns ok or a clean rejection. Compare its verdict to what we know
# about the module. This is the direct test of "Wax typing mirrors Wasm
# validation".
check=(check "$IN")
verdict="$(classify_wax "${check[@]}")"
case "$verdict:$EXPECT" in
  crash:*)
    # `check` is its own code path — the convert crash sweep above does not
    # exercise it, so a crash here would otherwise go unreported.
    finding CRASH HIGH "$IN" "${verdict#crash:} on: wax check $IN" \
      "$(repro "${check[@]}")" ;;
  rejected:valid)
    if ! grep -q "A branch hint may only prefix a conditional branch" "$ERRLOG" 2>/dev/null; then
      finding FALSE_REJECT HIGH "$IN" \
        "wax rejected a valid module: $(grep -m1 -i error "$ERRLOG" || true)" \
        "$(repro "${check[@]}")"
    fi ;;
  ok:invalid)
    finding FALSE_ACCEPT HIGH "$IN" \
      "wax's validator accepted a module documented as invalid" \
      "$(repro "${check[@]}")" ;;
  ok:unknown|rejected:unknown)
    # No documented verdict: differentially compare against the reference, for
    # any input it can read directly — a wasm binary, or WAT (wasm-tools parses
    # text too), which makes wax's WAT-parser verdict comparable to the
    # reference's parse+validate. REVIEW severity: a mismatch may be a genuine
    # divergence or just a proposal one side parses and the other does not.
    if [ "$FMT" = wasm ] || [ "$FMT" = wat ]; then
      # Compare wax's STRICT verdict against wasm-tools: wasm-tools (like the
      # spec reference interpreter) is always strict on reference validation,
      # whereas wax's default WAT check is deliberately relaxed there — an
      # undeclared [ref.func] target is auto-declared on lowering, so wax
      # accepts what wasm-tools rejects by design (docs/src/cli.md,
      # [--strict-validate]). Without [-s] that documented leniency reports as
      # a spurious divergence. A separate variable so the downstream oracles
      # keep exercising wax's default (relaxed) [$verdict].
      scheck=(check -s "$IN")
      sverdict="$(classify_wax "${scheck[@]}")"
      # [wt_validate] leaves its message beside its ARGUMENT, and [$IN] is the
      # caller's file — a corpus entry, or a mutation worker's temp file — so
      # validate a copy inside [$WORK] (removed by the trap above). Passing [$IN]
      # dropped a stray [$IN.err] next to every wat/wasm input any oracle run ever
      # saw, which nothing cleaned up: a mutation worker deletes its mutant, not
      # the sidecar (the /tmp accumulation), and a corpus sweep left one per file
      # in the corpus tree. This is the only [wt_validate] call whose argument the
      # oracle does not own; keep it that way.
      cp "$IN" "$WORK/in.$FMT"
      if wt_validate "$WORK/in.$FMT"; then ref=ok; else ref=rejected; fi
      report_diff=0
      diffmsg="wax says $sverdict, wasm-tools says $ref"
      if [ "$sverdict" != "$ref" ]; then
        if [ "$sverdict" = ok ] && [ "$ref" = rejected ] \
          && { grep -q "likely-confusing unicode" "$WORK/in.$FMT.err" \
               || wt_ahead_divergence "$WORK/in.$FMT.err" \
               || { [ "$FMT" = wat ] && grep -qE '\(do([[:space:]]|\)|$)' "$IN"; }; }; then
          # A known non-divergence where wax accepts and wasm-tools rejects:
          #   * a "Trojan Source" bidirectional control character in a string —
          #     the spec allows any UTF-8, so wax accepts it (and flags it with
          #     the confusable-unicode lint) where wasm-tools' text lexer refuses
          #     it; wax is correct; or
          #   * [cont.new] in a constant position (open PR #148, see
          #     [wt_ahead_divergence]); or
          #   * a folded legacy-exception [(try (do …) (catch …))] — valid WAT
          #     (wabt and wax accept it) that wasm-tools 1.254's text parser only
          #     takes unfolded.
          report_diff=0
        elif [ "$FMT" = wat ] && ! grep -q '[^[:space:]]' "$IN"; then
          # A whitespace-only WAT is a valid empty module to wax (and to
          # wat2wasm, which warns but accepts); only wasm-tools refuses a bare
          # empty top-level. That divergence is a reference quirk the text
          # mutator hits whenever it deletes every token — suppress it.
          report_diff=0
        elif [ "$FMT" = wat ] && [ "$sverdict" = rejected ] && [ "$ref" = ok ] \
          && wt_unparsed_annotation "$IN"; then
          # wax rejected the CONTENTS of a `(@metadata.code.…)` annotation, which
          # wasm-tools skips unread — its acceptance is silence, not a verdict
          # (see [wt_unparsed_annotation]).
          report_diff=0
        elif [ "$sverdict" = ok ] || [ "$FMT" = wat ]; then
          # wax MORE LENIENT (accepts what the reference rejects — the soundness
          # direction), or any WAT-text divergence: report directly.
          report_diff=1
        else
          # wax rejected a BINARY the reference accepts. wax fully and strictly
          # decodes the binary — including custom sections like `name`, which it
          # must read to recover names for wat/wax output — so it rightly rejects
          # malformed UTF-8 / bad lengths there that the reference leaves opaque.
          # To tell that custom-section noise from a genuine core-decode
          # divergence, strip all custom sections and re-test: if wax now accepts,
          # the rejection was custom-section-only (expected, suppress); if it
          # persists, the core genuinely diverges (report).
          if "$WASM_TOOLS" strip --all "$IN" -o "$WORK/stripped.wasm" 2>/dev/null \
            && [ "$(classify_wax -i wasm -f wat "$WORK/stripped.wasm" -o /dev/null)" = ok ]
          then
            report_diff=0
          else
            report_diff=1
            diffmsg="wax rejects the core (custom sections stripped), wasm-tools accepts"
          fi
        fi
      fi
      if [ "$report_diff" = 1 ]; then
        finding VALIDATOR_DIFF REVIEW "$IN" "$diffmsg" \
          "$(repro "${scheck[@]}"); wasm-tools validate --features all $IN"
      fi
    fi ;;
esac

# ---- 2b. Diagnostics shape: a rejection never repeats a diagnostic. ----
# Each diagnostic must be reported once, by the pass that owns it — a repeated
# line (same full span + severity + message in `--error-format json`) means two
# passes resolved and reported the same broken construct (the duplicate-report
# class the validator's `muted` pre-pass discipline exists to prevent). JSON
# rather than `short` so nested left-associative expressions that share a start
# position (`x as &t as &t`, `a.f(x).g(y)`) stay distinct by their end column.
# Only LOCATED diagnostics (`"startLine":1+`, excluding `Lexing.dummy_pos` at
# line 0) are compared — a location-less diagnostic (a binary-input entity with
# no source span) renders identically for distinct entities, so its repeats are
# not duplicate reports.
if [ "$verdict" = rejected ]; then
  dup="$(NO_COLOR=1 timeout -k 5 "$TIMEOUT" "$WAX" check --error-format json "$IN" 2>&1 >/dev/null \
    | grep -E '"startLine":[1-9]' | sort | uniq -d)"
  if [ -n "$dup" ]; then
    finding DIAG_DUP REVIEW "$IN" \
      "duplicated diagnostic: $(head -1 <<<"$dup")" \
      "NO_COLOR=1 $WAX check --error-format json $IN 2>&1 | grep -E '\"startLine\":[1-9]' | sort | uniq -d"
  fi
fi

# ---- 3. Emitter soundness: if wax accepts it, its binary must validate. ----
# Catches wax emitting an invalid binary from a module it considered valid
# (a bug in conversion/encoding, not validation). Only run when wax accepts.
if [ "$verdict" = ok ]; then
  emit=(-i "$FMT" -f wasm "$IN" -o "$WORK/cand.wasm")
  if [ "$(classify_wax "${emit[@]}")" = ok ] && ! wt_validate "$WORK/cand.wasm" \
     && ! wt_ahead_divergence "$WORK/cand.wasm.err"; then
    # [cont.new] in a constant position (a global initializer) is a deliberate wax
    # choice tracking the still-open stack-switching PR #148 ("Make cont.new a
    # constant expression", src/lib-wax/typing.ml). No released wasm-tools accepts
    # it yet, so its rejection is not a wax bug — suppress. Remove this skip once
    # that PR merges and the pinned wasm-tools catches up.
    finding FALSE_ACCEPT HIGH "$IN" \
      "wax accepted the module but emitted a binary wasm-tools rejects: $(head -1 "$WORK/cand.wasm.err")" \
      "$(repro "${emit[@]}") && wasm-tools validate --features all $WORK/cand.wasm"
  fi
fi

# The remaining oracles only make sense when wax accepts the input.
[ "$verdict" = ok ] || exit 0

# ---- 3b. Text emitter soundness: the WAT *text* must be valid too. ----
# The dual of oracle 3: that one validates the emitted binary, but the text
# printer is a separate code path, so a module can encode to a valid binary yet
# print to invalid WAT (e.g. an out-of-f32-range value: the binary stores its
# rounded f32 bits, but the printer emitted the original out-of-range literal as
# an [f32.const], which the text parser rejects). Emit with [--desugar] so the
# Wax-only annotations ([(@string …)] etc.) become core wasm that wasm-tools can
# read; [--desugar] cleanly errors (skipped by [classify_wax]) on an unresolved
# [(@if …)], so this only fires on genuinely invalid emitted text.
demit=(--desugar -i "$FMT" -f wat "$IN" -o "$WORK/cand.wat")
if [ "$(classify_wax "${demit[@]}")" = ok ] && ! wt_validate "$WORK/cand.wat" \
   && ! grep -qE "likely-confusing unicode|expected at least one module field|non-constant operator: visit_cont_new|branch_hint annotation: duplicate annotation" \
        "$WORK/cand.wat.err" \
   && ! grep -qE '\(item \$|\(do([[:space:]]|\)|$)' "$WORK/cand.wat"; then
  # Rejections that are not wax bugs — wasm-tools text is stricter than the spec,
  # or trips on a deliberate wax text extension the emitted BINARY renders in
  # standard form:
  #   * [likely-confusing unicode]   — an RTL override etc. in an export name; the
  #     spec allows any UTF-8 (the reference interpreter accepts it).
  #   * [expected at least one module field] — the empty-module text an unnamed
  #     field-less module prints to (a content drop would surface in a round-trip
  #     oracle instead).
  #   * [non-constant operator: visit_cont_new] — [cont.new] in a constant
  #     position, tracking the open stack-switching PR #148 (see oracle 3 above).
  #   * the [(item $id "name")] compact-import extension ([expected a string]) — a
  #     documented wax text-only convenience (compact-import-item-id.t) so a
  #     shared-type import can be referenced by name; the emitted binary is the
  #     standard name-only form and validates.
  #   * a folded legacy-exception [(try (do …) (catch …) (catch_all …))] — valid
  #     WAT (wabt's wat2wasm and wax's own reader accept it; the binary
  #     validates), but wasm-tools 1.254's text parser only takes the unfolded
  #     legacy [try … catch … end] form.
  #   * [branch_hint annotation: duplicate annotation] — a wasm-tools bug. The
  #     proposal's own branch_hint.wast places [(@…)] *before* the folded group
  #     and binds it to the branch opcode; wax and binaryen match that. wasm-tools
  #     binds a folded annotation positionally to the group's first instruction
  #     (the condition), so two hints on branches sharing a leading operand (a
  #     hinted [if] as the condition of another hinted [if]) collapse onto one
  #     offset and it rejects the module. wax encodes the two hints on distinct
  #     [if] opcodes (the binary validates; binaryen and wasmtime accept the
  #     text). See UPSTREAM-wasm-tools-branch-hint.md.
  finding FALSE_ACCEPT HIGH "$IN" \
    "wax accepted the module but emitted WAT text wasm-tools rejects: $(head -1 "$WORK/cand.wat.err")" \
    "$(repro "${demit[@]}") && wasm-tools validate --features all $WORK/cand.wat"
fi

# ---- 4. Idempotence: formatting is a fixed point. ----
# Only for text formats (binary "formatting" is re-encoding, covered elsewhere).
if [ "$FMT" = wat ] || [ "$FMT" = wax ]; then
  a1=(-i "$FMT" -f "$FMT" "$IN" -o "$WORK/fmt1")
  if [ "$(classify_wax "${a1[@]}")" = ok ]; then
    a2=(-i "$FMT" -f "$FMT" "$WORK/fmt1" -o "$WORK/fmt2")
    if [ "$(classify_wax "${a2[@]}")" = ok ] \
       && ! diff -q "$WORK/fmt1" "$WORK/fmt2" >/dev/null; then
      finding IDEMPOTENCE REVIEW "$IN" \
        "format is not a fixed point (fmt1 != fmt2)" \
        "$(repro "${a1[@]}") && $(repro "${a2[@]}") && diff $WORK/fmt1 $WORK/fmt2"
    fi
  fi
fi

# ---- 5. Round-trip: the decompiled wax must recompile to a valid binary. ----
# Skip when the input is already wax (the via-wax path would be the identity).
# We deliberately do NOT textually compare x->wasm against x->wax->wasm: wax
# legitimately reorders locals, renumbers/dedups types and rewrites the name
# section, so two semantically-equal binaries differ textually. Instead we check
# that decompilation produces wax that recompiles AND that the reference
# validator accepts the result — catching round-trips that quietly corrupt the
# module. Behavioural equivalence is left to the execution oracle (see README).
if [ "$FMT" != wax ]; then
  wa=(-i "$FMT" -f wax "$IN" -o "$WORK/mid.wax")
  if [ "$(classify_wax "${wa[@]}")" = ok ]; then
    rb=(-i wax -f wasm "$WORK/mid.wax" -o "$WORK/via.wasm")
    r="$(classify_wax "${rb[@]}")"
    if [ "$r" != ok ]; then
      finding ROUNDTRIP HIGH "$IN" \
        "x->wax does not recompile (${r#crash:}${r/ok/})" \
        "$(repro "${wa[@]}") && $(repro "${rb[@]}")"
    elif ! wt_validate "$WORK/via.wasm" \
         && ! wt_ahead_divergence "$WORK/via.wasm.err"; then
      finding ROUNDTRIP HIGH "$IN" \
        "x->wax->wasm is rejected by wasm-tools: $(head -1 "$WORK/via.wasm.err")" \
        "$(repro "${wa[@]}") && $(repro "${rb[@]}") && wasm-tools validate --features all $WORK/via.wasm"
    elif orig_hist="$(width_op_histogram "$IN")" \
         && via_hist="$(width_op_histogram "$WORK/via.wasm")" \
         && [ "$orig_hist" != "$via_hist" ]; then
      # The recompiled binary validates but a width-sensitive opcode changed width
      # (or count) — the width-eraser class, which both sides validate through.
      # Generalizes drop-width.sh to arbitrary corpus/smith/mutant inputs, which
      # carry no assertions for the execution oracles.
      finding WIDTHDRIFT HIGH "$IN" \
        "round-trip changed a width-sensitive opcode (div/rem/shift/trunc_f/ordered-compare/eq_ne/convert/float-method histogram: [${orig_hist//$'\n'/; }] -> [${via_hist//$'\n'/; }])" \
        "$(repro "${wa[@]}") && $(repro "${rb[@]}") && diff <(wasm-tools print $IN | grep -oE 'i(32|64)\.(div|rem|shr)_[su]|i(32|64)\.shl|i(32|64)\.trunc_f(32|64)_[su]|i(32|64)\.(lt|gt|le|ge)_[su]|f(32|64)\.(lt|gt|le|ge)|i(32|64)\.(eq|ne)\b|f(32|64)\.convert_i(32|64)_[su]\b|f(32|64)\.(sqrt|abs|ceil|floor|trunc|nearest)\b' | sed -E 's/\.(eq|ne)\$/.eq_ne/' | sort) <(wasm-tools print $WORK/via.wasm | grep -oE 'i(32|64)\.(div|rem|shr)_[su]|i(32|64)\.shl|i(32|64)\.trunc_f(32|64)_[su]|i(32|64)\.(lt|gt|le|ge)_[su]|f(32|64)\.(lt|gt|le|ge)|i(32|64)\.(eq|ne)\b|f(32|64)\.convert_i(32|64)_[su]\b|f(32|64)\.(sqrt|abs|ceil|floor|trunc|nearest)\b' | sed -E 's/\.(eq|ne)\$/.eq_ne/' | sort)"
    fi
  fi
fi

# ---- 5b. Faithful round-trip: --faithful re-lowers the reachable structure. ----
# The dual of oracle 5's width histogram, stricter in what it compares (the whole
# reachable instruction SHAPE, not just the width-sensitive families) and scoped
# to the FAITHFUL round trip. [--faithful] decompilation turns off the
# stream-reshaping recoveries (eq+eqz->ne, the flat br_on_cast_fail chain's
# match-ladder recovery), so a faithful decompile+recompile must reproduce the
# reachable opcode sequence — modulo the value-inert normalisations
# [opcode_sequence] folds out (widths, compiler casts, recompiler fusions, dead
# code; each documented there). A diff is a fidelity break in a gated recovery.
#
# The reference is the input COMPILED to a binary ([wat]->[wasm], desugaring the
# Wax [(@string ...)] sugar exactly as the faithful round trip does; a [wasm]
# input is already the reference). Comparing binary-to-binary this way — rather
# than printing a [.wat] input directly — keeps the sugar expansion from reading
# as drift. (Only for wat/wasm input: --faithful applies to decompilation, and a
# wax input's "decompile" is a reprint.)
if [ "$FMT" != wax ]; then
  if [ "$FMT" = wasm ]; then
    ref="$IN"
  else
    ref="$WORK/faithful_ref.wasm"
    [ "$(classify_wax -i "$FMT" -f wasm "$IN" -o "$ref")" = ok ] || ref=""
  fi
  fwa=(-i "$FMT" -f wax --faithful "$IN" -o "$WORK/faithful.wax")
  if [ -n "$ref" ] && [ "$(classify_wax "${fwa[@]}")" = ok ]; then
    frb=(-i wax -f wasm "$WORK/faithful.wax" -o "$WORK/faithful.wasm")
    rf="$(classify_wax "${frb[@]}")"
    if [ "$rf" != ok ]; then
      finding FAITHDRIFT HIGH "$IN" \
        "--faithful decompilation does not recompile (${rf#crash:}${rf/ok/})" \
        "$(repro "${fwa[@]}") && $(repro "${frb[@]}")"
    elif ! wt_validate "$WORK/faithful.wasm" \
         && ! wt_ahead_divergence "$WORK/faithful.wasm.err"; then
      finding FAITHDRIFT HIGH "$IN" \
        "--faithful round-trip is rejected by wasm-tools: $(head -1 "$WORK/faithful.wasm.err")" \
        "$(repro "${fwa[@]}") && $(repro "${frb[@]}") && wasm-tools validate --features all $WORK/faithful.wasm"
    elif orig_seq="$(opcode_sequence "$ref")" \
         && via_seq="$(opcode_sequence "$WORK/faithful.wasm")" \
         && [ "$orig_seq" != "$via_seq" ]; then
      finding FAITHDRIFT HIGH "$IN" \
        "--faithful round-trip changed the opcode stream ($(diff <(printf '%s\n' "$orig_seq") <(printf '%s\n' "$via_seq") | grep -E '^[<>]' | paste -sd' ' -))" \
        "$(repro "${fwa[@]}") && $(repro "${frb[@]}") && diff <(wasm-tools print $WORK/faithful_ref.wasm 2>/dev/null || wasm-tools print $IN) <(wasm-tools print $WORK/faithful.wasm)"
    fi
  fi
fi

# ---- 5c. Width check: RETIRED (the typer owns the invariant now). ----
# There used to be a WIDTHCHECK leg here, running the decompile under
# [--debug width-check] to report a value whose recorded Wasm width the decompiled
# Wax would not re-infer. It asserted that [From_wasm]'s per-consumer pin
# heuristics covered every width eraser. Those heuristics are gone: the typer
# reconciles each recorded width itself and PINS a value that would default wrong
# (see [Wax_lang.Typing.f]'s [~width_check]), so what the leg detected — "a pin is
# missing here" — is no longer a defect but the normal mechanism, and the leg would
# fire on every module that exercises it. Nothing is left unguarded:
#
#   * an ANCHORED disagreement (a width no pin can correct: the value's type is
#     fixed by its context, so a cast would convert it) is still an error in EVERY
#     mode, so it arrives through the plain decompile legs — [classify_wax] reads
#     the exit as [rejected] and oracles 5/6 report it as a ROUNDTRIP finding, with
#     the typer's own message in [$ERRLOG]. On a valid module it never fires (it
#     means the module does not typecheck, cf. oracle 2).
#   * a RECORDING gap — [From_wasm] emitting a width-sensitive value it never
#     recorded an expectation for — is invisible to the reconciliation by
#     construction (it can only compare what was recorded), whether it reports or
#     repairs. That is the residual risk, and it is owned end to end by the width
#     histogram (oracle 5, WIDTHDRIFT), the opcode-stream compare (oracle 5b,
#     FAITHDRIFT) and the deterministic fuzz/drop-width.sh sweep, none of which
#     consult the recorded widths at all.
#
# [--debug width-check] itself stays: it is the developer's detector (turn the
# backstop back into a report to find out WHERE a repair is happening and why), and
# test/cram-tests/width-check-erasers.t pins its behaviour.

# ---- 6. Wax round-trip stability: wax -> wasm -> wax -> wasm re-validates. ----
# The dual of oracle 5 for a wax input (which 5 skips): compile, then decompile,
# then recompile, and check the result still validates. A break here means the
# two directions do not compose on this program. We start only from a wax->wasm
# that already validates (an invalid emission is oracle 3's FALSE_ACCEPT, not a
# round-trip bug) so the two oracles do not double-report the same root cause.
if [ "$FMT" = wax ]; then
  c1=(-i wax -f wasm "$IN" -o "$WORK/rt1.wasm")
  if [ "$(classify_wax "${c1[@]}")" = ok ] && wt_validate "$WORK/rt1.wasm"; then
    dc=(-i wasm -f wax "$WORK/rt1.wasm" -o "$WORK/rt.wax")
    rdc="$(classify_wax "${dc[@]}")"
    c2=(-i wax -f wasm "$WORK/rt.wax" -o "$WORK/rt2.wasm")
    if [ "$rdc" != ok ]; then
      finding ROUNDTRIP HIGH "$IN" \
        "wax->wasm decompiles back but fails: $rdc" \
        "$(repro "${c1[@]}") && $(repro "${dc[@]}")"
    elif rc2="$(classify_wax "${c2[@]}")"; [ "$rc2" != ok ]; then
      finding ROUNDTRIP HIGH "$IN" \
        "wax->wasm->wax does not recompile: $rc2" \
        "$(repro "${dc[@]}") && $(repro "${c2[@]}")"
    elif ! wt_validate "$WORK/rt2.wasm" \
         && ! wt_ahead_divergence "$WORK/rt2.wasm.err"; then
      finding ROUNDTRIP HIGH "$IN" \
        "wax->wasm->wax->wasm is rejected by wasm-tools: $(head -1 "$WORK/rt2.wasm.err")" \
        "$(repro "${c1[@]}") && $(repro "${dc[@]}") && $(repro "${c2[@]}") && wasm-tools validate --features all $WORK/rt2.wasm"
    elif b1="$(roundtrip_struct_bag "$WORK/rt1.wasm")" \
         && b2="$(roundtrip_struct_bag "$WORK/rt2.wasm")" \
         && [ "$b1" != "$b2" ]; then
      # Both binaries validate, but the decompile+recompile changed the
      # load-bearing structure — the SILENT type-drift flavor of the
      # dropped-annotation bug (see roundtrip_struct_bag). A dropped `let x: t`
      # whose initializer re-infers a different type still recompiles here, so
      # the validity checks above miss it; only this bag comparison sees it.
      finding STRUCT_DRIFT HIGH "$IN" \
        "wax->wasm->wax changed load-bearing structure though both validate (ref.null/local/const bag differs)" \
        "$(repro "${c1[@]}") && $(repro "${dc[@]}") && $(repro "${c2[@]}") && diff <(wasm-tools strip --all $WORK/rt1.wasm -o - | wasm-tools print) <(wasm-tools strip --all $WORK/rt2.wasm -o - | wasm-tools print)"
    fi
  fi
fi

# ---- 7. Cross-stage consistency: check-accepts => convert-accepts. ----
# `check` (validation) and a cross-format conversion (which runs lowering) must
# agree: once the typer/validator has accepted a text module, lowering it to a
# different format must not then cleanly REJECT it. Such a rejection is an
# under-rejection — the typer accepted something a later stage refuses, breaking
# "Wax typing mirrors Wasm validation" (e.g. an unchecked intrinsic arity, or a
# non-constant operand in a constant position, that only the lowering catches).
# A CRASH in these conversions is already oracle 1's; and a wasm binary input is
# trusted by the converter (not re-validated), so this applies to text input
# only — where the typer is the thing under test. (Reached only with verdict=ok.)
if [ "$FMT" = wat ] || [ "$FMT" = wax ]; then
  for out in wat wax wasm; do
    [ "$out" = "$FMT" ] && continue # same-format is a reprint, not a lowering
    conv=(-i "$FMT" -f "$out" "$IN" -o "$WORK/conv.$out")
    if [ "$(classify_wax "${conv[@]}")" = rejected ]; then
      # A module with unresolved conditional-compilation annotations
      # (#[if]/#[else] in wax, (@if) in wat) is accepted by `check` — the
      # path-sensitive check validates every branch — but legitimately cannot be
      # lowered to a binary until specialized with -D. That is documented
      # behavior, not a typer under-rejection, so skip this one rejection reason;
      # any other rejection at this step still fires. (classify_wax left the
      # conversion's stderr in $ERRLOG.)
      grep -qi "Conditional annotations cannot be emitted" "$ERRLOG" && continue
      # Likewise a construct valid in every configuration but lowered
      # differently in some (a literal or cast typed by a conditional alias, a
      # field at a different position in each branch's struct type, an
      # operation whose instruction its operands' types pick): the typer
      # reports it when lowering the unresolved module, by design. Any other
      # rejection of a checked module, a lowered module failing validation
      # included, is a lowering bug: an over-rejection, or a configuration-
      # dependent form the typer does not report. The message wraps, hence the
      # flattening.
      tr -s ' \n' ' ' <"$ERRLOG" | grep -qi "no single WebAssembly form" &&
        continue
      finding UNDER_REJECT HIGH "$IN" \
        "wax check accepts but ${FMT}->${out} rejects it (typer under-rejects): $(grep -m1 -i error "$ERRLOG" || true)" \
        "$(repro "${check[@]}") && $(repro "${conv[@]}")"
    fi
  done
fi

# ---- 7b. Binary validation parity: the binary and text validators must agree. --
# The dual of oracle 7 for a *binary* input. wax validates a binary via one AST
# path (decode -> [Binary_to_text] -> [Validation.f]); rendering the same module
# to WAT and validating that goes parse -> [Validation.f] — the SAME validator on
# an AST built the other way. Since wax already ACCEPTED this binary (verdict=ok,
# guarded above), a WAT rendering that `check` then REJECTS means the binary
# path is too lenient: an under-rejection (it accepted a malformed binary the text
# form catches — e.g. an out-of-bounds index whose synthesized no-location name
# was mistaken for a recovery placeholder). The decompile trusts the binary, so it
# runs even on a malformed one. Ground-truth-free: wax vs itself across
# representations. Only WAT (not WAX): WAT re-validates through the same
# [Validation.f], whereas WAX would route through the typer + simplify pass, whose
# legitimate differences would be false positives here.
if [ "$FMT" = wasm ]; then
  vparity="$WORK/parity_val.wat"
  if [ "$(classify_wax -i wasm -f wat "$IN" -o "$vparity")" = ok ] \
     && [ "$(classify_wax check "$vparity")" = rejected ]; then
    finding VALIDATION_PARITY HIGH "$IN" \
      "wax accepts the binary but rejects its wat rendering (binary validator too lenient): $(grep -m1 -i error "$ERRLOG" || true)" \
      "$(repro "${check[@]}") && $WAX -i wasm -f wat $IN -o $vparity && $WAX check $vparity"
  fi
fi

# ---- 8. Lint parity: the same program lints the same as wax and as wat. ----
# The typer (lib-wax) and the validator (lib-wasm) mirror most lints, so a
# warning that fires on one text form but not the equivalent other is a parity
# break (e.g. shift-count-overflow, a tautological comparison, a constant trap).
# Compare the SET of warning codes — locations differ between the two forms —
# minus the intentionally one-sided lints (precedence, call-order,
# bitwise-condition and upcast are wax-only: they are about Wax
# syntax, the written order of a call's operands,
# an infix `&` condition, or `as` where an ascription would do; eager-select's wasm side covers only folded selects; the
# naming lints fire only while decompiling wasm->wax, never in a `check`).
parity_excl='precedence|call-order|bitwise-condition|upcast|eager-select|naming-conflict|reserved-word-rename|generated-name|compound-assignment|field-punning|redundant-annotation'
# Value-dependent lints read an operand's VALUE or concrete TYPE. A hole ([_]) or
# under-specified literal ([{}]) in the decompiled wax hides that from the typer,
# while the lowered wat exposes the concrete operand to the validator — so a
# one-sided fire on such a program is a decompiler-representation artifact, not a
# linter gap. [unused-label], [loop-runs-once], [dead-code] and [nullable-access] join them: a hole marks decompiled
# code, whose dead statements ([_] after a [return]/[br], a [br_on_null 'l _]
# past an unconditional [br]) are dropped or collapsed by lowering — so the wax
# form flags the dead statement (or counts the dead label use) while the lowered
# wat, having nothing there, does not. They stay compared on hole-free wax (where
# a genuine gap surfaces: both linters agree on hand-written Wax), and are
# dropped only when the wax form below contains a hole or an empty struct literal.
value_lints='shift-count-overflow|constant-trap|constant-condition|tautological-comparison|redundant-operation|cast-always-fails|unused-result|unused-label|loop-runs-once|dead-code|nullable-access'
lint_codes() { # $1 = file; $2 = exclusion regex (extended-regex, whole-line)
  timeout -k 5 "$TIMEOUT" "$WAX" check -W all=warning \
    --error-format json "$1" 2>&1 >/dev/null \
    | grep -oE '"warning":"[^"]+"' | sed 's/.*:"//; s/"$//' \
    | grep -vxE "$2" \
    | sort -u
}
# The wax form of the program (decompiled + simplified for wat/wasm input; the
# input itself for wax); skip if the conversion fails.
waxf="$IN"
[ "$FMT" = wax ] || {
  waxf="$WORK/parity.wax"
  [ "$(classify_wax -i "$FMT" -f wax "$IN" -o "$waxf")" = ok ] || waxf=""
}
# Derive the wat form FROM the wax form so both lint identical content: this
# isolates the two linters from the wasm->wax simplify vs literal wasm->wat
# decompiler difference (which strips redundant casts on the wax side only, a
# by-design decompiler property, not a lint bug). A wax input needs no decompile,
# so its wat rendering is already a faithful reprint.
watf=""
[ -n "$waxf" ] && {
  watf="$WORK/parity.wat"
  [ "$(classify_wax -i wax -f wat "$waxf" -o "$watf")" = ok ] || watf=""
}
if [ -n "$waxf" ] && [ -n "$watf" ]; then
  # A hole ([_] as a token) or empty struct literal ([{}]) means the wax hides
  # an operand value/type the lowered wat exposes; drop the value-dependent lints
  # from the comparison then (see [value_lints]).
  excl="$parity_excl"
  if grep -qE '(^|[^A-Za-z0-9_])_([^A-Za-z0-9_]|$)|\{[[:space:]]*\}' "$waxf"; then
    excl="$excl|$value_lints"
  fi
  cwax="$(lint_codes "$waxf" "$excl")"
  cwax_all="$(lint_codes "$waxf" "^$")"
  cwat="$(lint_codes "$watf" "$excl")"
  if [ "$cwax" != "$cwat" ]; then
    only_wax="$(comm -23 <(printf '%s\n' "$cwax") <(printf '%s\n' "$cwat"))"
    only_wat="$(comm -13 <(printf '%s\n' "$cwax") <(printf '%s\n' "$cwat"))"
    # redundant-operation is a wax-side superset: the Wax typer reports every
    # arithmetic identity/absorbing operation structurally, whereas the
    # validator's stack-based lint cannot see one whose other operand is impure
    # (a call etc. clears its purity stack — and for an absorbing op the
    # "always N" result would then be unsound anyway). So a WAX-ONLY
    # redundant-operation is the expected one-sided asymmetry and is dropped; a
    # WAT-ONLY one (the validator firing what the typer does not) would be a real
    # bug and is kept.
    only_wax="$(printf '%s\n' "$only_wax" | grep -vxE 'redundant-operation' || true)"
    # A reference upcast is [upcast] on the Wax side and [redundant-operation]
    # on the Wasm side, so a WAT-only redundant-operation is expected when the
    # Wax form reports an upcast.
    if printf '%s\n' "$cwax_all" | grep -qxF upcast; then
      only_wat="$(printf '%s\n' "$only_wat" | grep -vxE 'redundant-operation' || true)"
    fi
    # [unused-field] on a TYPE is wax-side one-sided for the same reason: it asks
    # whether the SOURCE names the definition, and Wax infers types the wat form
    # must spell. A reftype can only name a type, so an inferred Wax type — a
    # global's ([const g = f]), a local's ([let x = h]), a block's result —
    # becomes an explicit [(ref $t)] the validator counts as a use. Both linters
    # are right about their own input, and the wax report is the actionable one
    # (deleting the definition recompiles: the lowering interns an anonymous type
    # in its place), so it must stay. Dropped only when EVERY wax-only
    # [unused-field] is about a type: one about any other index space — a
    # function, global, table, segment, import — has no such inference story and
    # is kept, as is a WAT-ONLY fire (the validator seeing what the typer does
    # not). Genuine typer-side type over-reports do exist (a table's element type
    # and an import's signature type went unrecorded until this exemption was
    # written) and are pinned by cram tests instead of by this arm.
    if printf '%s\n' "$only_wax" | grep -qxF 'unused-field' \
       && ! timeout -k 5 "$TIMEOUT" "$WAX" check -W all=warning \
            --error-format short "$waxf" 2>&1 \
          | grep -F '[unused-field]' | grep -qv "The type '"; then
      only_wax="$(printf '%s\n' "$only_wax" | grep -vxF 'unused-field' || true)"
    fi
    # [unused-field] on a TYPE ALIAS is wat-side one-sided, the mirror image: a
    # cast or an ascription can name an alias in Wax ([x as d], [(e : d)]) but
    # not in the wat it lowers to (an instruction such as [f64.promote_f32], or
    # nothing), so an alias only such a use names is unreferenced in the wat.
    # Both linters are right about their own input. The same holds for a
    # constant used as a key of a keyed [dispatch] or [br_table] bracket
    # ([K -> 'a]): the key is folded into the table, so a global only keys name
    # is unreferenced in the wat. Dropped only when EVERY [unused-field] the wat
    # form reports is about a type alias, or about a global the wax form writes
    # as a key ([NAME ->]).
    if printf '%s\n' "$only_wat" | grep -qxF 'unused-field'; then
      unexplained=0
      while IFS= read -r msg; do
        case "$msg" in
          *"The type alias '"*) ;;
          *"The global '\$"*)
            g="${msg#*The global \'\$}"; g="${g%%\'*}"
            ge="$(printf '%s' "$g" | sed 's/[][\.*^$+?(){}|/]/\\&/g')"
            grep -qE "(^|[^[:alnum:]_])${ge}[[:space:]]*->" "$waxf" \
              || unexplained=1 ;;
          *) unexplained=1 ;;
        esac
      done < <(timeout -k 5 "$TIMEOUT" "$WAX" check -W all=warning \
                 --error-format short "$watf" 2>&1 | grep -F '[unused-field]')
      if [ "$unexplained" = 0 ]; then
        only_wat="$(printf '%s\n' "$only_wat" | grep -vxF 'unused-field' || true)"
      fi
    fi
    if [ -n "$only_wax" ] || [ -n "$only_wat" ]; then
      dw="$(printf '%s' "$only_wax" | paste -sd, -)"
      dt="$(printf '%s' "$only_wat" | paste -sd, -)"
      finding LINT_PARITY REVIEW "$IN" \
        "lint sets differ between the wax and wat form (wax-only: ${dw:-none}; wat-only: ${dt:-none})" \
        "wax check -W all=warning $waxf; wax check -W all=warning $watf"
    fi
  fi
fi

exit 0
