open Ast

let map_instr f instr =
  let rec go instr =
    let desc =
      match instr.desc with
      | Block { label; typ; block } ->
          Block
            { label; typ; block = { block with desc = List.map go block.desc } }
      | Loop { label; typ; block } ->
          Loop
            { label; typ; block = { block with desc = List.map go block.desc } }
      | While { label; cond; step; block } ->
          While
            {
              label;
              cond = go cond;
              step = Option.map go step;
              block = { block with desc = List.map go block.desc };
            }
      | If { label; typ; cond; if_block; else_block; logical } ->
          If
            {
              label;
              typ;
              cond = go cond;
              if_block = { if_block with desc = List.map go if_block.desc };
              else_block =
                Option.map
                  (fun (b : (_ instr list, _) Ast.annotated) ->
                    { b with desc = List.map go b.desc })
                  else_block;
              logical;
            }
      | TryTable { label; typ; block; catches } ->
          TryTable
            {
              label;
              typ;
              block = { block with desc = List.map go block.desc };
              catches;
            }
      | Try { label; typ; block; catches; catch_all } ->
          Try
            {
              label;
              typ;
              block = { block with desc = List.map go block.desc };
              catches =
                List.map
                  (fun (tag, block) ->
                    ( tag,
                      { block with Annot.desc = List.map go block.Annot.desc }
                    ))
                  catches;
              catch_all =
                Option.map
                  (fun (b : (_ instr list, location) Ast.annotated) ->
                    { b with desc = List.map go b.desc })
                  catch_all;
            }
      | TryCatch { label; typ; block; arms } ->
          TryCatch
            {
              label;
              typ;
              block = { block with desc = List.map go block.desc };
              arms =
                List.map
                  (fun a ->
                    {
                      a with
                      arm_body =
                        { a.arm_body with desc = List.map go a.arm_body.desc };
                    })
                  arms;
            }
      | ( Unreachable | Nop | Hole | Null | Get _ | Path _ | Char _ | String _
        | Int _ | Float _ | StructDefault _ | Fallthrough ) as x ->
          x
      | Set (idx, op, v) -> Set (idx, op, go v)
      | Tee (idx, v) -> Tee (idx, go v)
      | Labelled (l, v) -> Labelled (l, go v)
      | Call (target, args) -> Call (go target, List.map go args)
      | TailCall (target, args) -> TailCall (go target, List.map go args)
      | Cast (v, t) -> Cast (go v, t)
      | CastDesc (v, t, d) -> CastDesc (go v, t, go d)
      | Test (v, t) -> Test (go v, t)
      | NonNull v -> NonNull (go v)
      | Struct (idx, fields) ->
          Struct (idx, List.map (fun (i, v) -> (i, Option.map go v)) fields)
      | StructDesc (d, fields) ->
          StructDesc (go d, List.map (fun (i, v) -> (i, Option.map go v)) fields)
      | StructDefaultDesc d -> StructDefaultDesc (go d)
      | StructGet (v, idx) -> StructGet (go v, idx)
      | GetDescriptor v -> GetDescriptor (go v)
      | StructSet (v, idx, w) -> StructSet (go v, idx, go w)
      | Array (idx, len, init) -> Array (idx, go len, go init)
      | ArrayDefault (idx, len) -> ArrayDefault (idx, go len)
      | ArrayFixed (idx, elems) -> ArrayFixed (idx, List.map go elems)
      | ArraySegment (idx, seg, off, len) ->
          ArraySegment (idx, seg, go off, go len)
      | ArrayGet (arr, idx) -> ArrayGet (go arr, go idx)
      | ArraySet (arr, idx, val_) -> ArraySet (go arr, go idx, go val_)
      | BinOp (op, l, r) -> BinOp (op, go l, go r)
      | UnOp (op, v) -> UnOp (op, go v)
      | Let (bindings, body) -> Let (bindings, Option.map go body)
      | Br (label, v) -> Br (label, Option.map go v)
      | Br_if (label, v) -> Br_if (label, go v)
      | On (i, h) -> On (go i, h)
      | Br_table (labels, keys, v) -> Br_table (labels, keys, go v)
      | Dispatch { label; typ; index; cases; keys; default; arms } ->
          Dispatch
            {
              label;
              typ;
              index = go index;
              cases;
              keys;
              default;
              arms =
                List.map
                  (fun (l, body) ->
                    (l, { body with Annot.desc = List.map go body.Annot.desc }))
                  arms;
            }
      | Match { label; typ; scrutinee; arms; default } ->
          Match
            {
              label;
              typ;
              scrutinee = go scrutinee;
              arms =
                List.map
                  (fun (pat, body) ->
                    (pat, { body with Annot.desc = List.map go body.Annot.desc }))
                  arms;
              default = { default with desc = List.map go default.desc };
            }
      | Br_on_null (label, v) -> Br_on_null (label, go v)
      | Br_on_non_null (label, v) -> Br_on_non_null (label, go v)
      | Br_on_cast (label, t, v) -> Br_on_cast (label, t, go v)
      | Br_on_cast_fail (label, t, v) -> Br_on_cast_fail (label, t, go v)
      | Br_on_cast_desc_eq (label, t, v, d) ->
          Br_on_cast_desc_eq (label, t, go v, go d)
      | Br_on_cast_desc_eq_fail (label, t, v, d) ->
          Br_on_cast_desc_eq_fail (label, t, go v, go d)
      | Throw (idx, args) -> Throw (idx, List.map go args)
      | ThrowRef v -> ThrowRef (go v)
      | ContNew (ct, v) -> ContNew (ct, go v)
      | ContBind (src, dst, args) -> ContBind (src, dst, List.map go args)
      | Suspend (tag, args) -> Suspend (tag, List.map go args)
      | Resume (ct, handlers, args) -> Resume (ct, handlers, List.map go args)
      | ResumeThrow (ct, tag, handlers, args) ->
          ResumeThrow (ct, tag, handlers, List.map go args)
      | ResumeThrowRef (ct, handlers, args) ->
          ResumeThrowRef (ct, handlers, List.map go args)
      | Switch (ct, tag, args) -> Switch (ct, tag, List.map go args)
      | Return v -> Return (Option.map go v)
      | Sequence instrs -> Sequence (List.map go instrs)
      | Select (cond, t, e) -> Select (go cond, go t, go e)
      | If_annotation { cond; then_body; else_body } ->
          If_annotation
            {
              cond;
              then_body = { then_body with desc = List.map go then_body.desc };
              else_body =
                Option.map
                  (fun (b : (_ instr list, location) Ast.annotated) ->
                    { b with desc = List.map go b.desc })
                  else_body;
            }
    in
    {
      desc;
      info = f instr.info;
      hints = instr.hints;
      expected = instr.expected;
    }
  in
  go instr

(* Share-preserving list map: returns [l] itself when [f] leaves every element
   physically unchanged, allocating a cons cell only where something changed (so
   an untouched suffix is shared, not rebuilt). Non-tail-recursive like the
   passes' own list rewriters — the recursion depth is a statement list's length,
   not the whole tree's. *)
let rec smart_map f l =
  match l with
  | [] -> l
  | x :: xs ->
      let y = f x in
      let ys = smart_map f xs in
      if y == x && ys == xs then l else y :: ys

let smart_opt f o =
  match o with
  | None -> o
  | Some x ->
      let y = f x in
      if y == x then o else Some y

(* Share-preserving rewrite of a block ([block] on its statement list) and of an
   optional block. Top-level (not closures inside [map_desc]) so they allocate
   nothing per node — called fully applied, [block] is just passed through. *)
let smart_block block (b : (_ instr list, location) Ast.annotated) =
  let d = block b.desc in
  if d == b.desc then b else { b with desc = d }

let smart_block_opt block o =
  match o with
  | None -> o
  | Some b ->
      let b' = smart_block block b in
      if b' == b then o else Some b'

(* Structurally rebuild an [instr_desc], rewriting each nested operand with
   [instr] and each nested statement list with [block], but returning the
   *original* desc (physically) when nothing changed — so a pass that leaves a
   subtree untouched allocates nothing for it. Exhaustive over [instr_desc]; a
   new constructor makes this fail to compile rather than silently skip its
   children. This is what lets the Wasm→Wax recovery passes (which usually return
   an unchanged AST) avoid rebuilding the whole tree. The helper calls are fully
   applied (no per-node closures). *)
let map_desc ~instr ~block (desc : 'i instr_desc) : 'i instr_desc =
  match desc with
  | Block { label; typ; block = b } ->
      let b' = smart_block block b in
      if b' == b then desc else Block { label; typ; block = b' }
  | Loop { label; typ; block = b } ->
      let b' = smart_block block b in
      if b' == b then desc else Loop { label; typ; block = b' }
  | While { label; cond; step; block = b } ->
      let c = instr cond
      and s = smart_opt instr step
      and b' = smart_block block b in
      if c == cond && s == step && b' == b then desc
      else While { label; cond = c; step = s; block = b' }
  | If { label; typ; cond; if_block; else_block; logical } ->
      let c = instr cond
      and ib = smart_block block if_block
      and eb = smart_block_opt block else_block in
      if c == cond && ib == if_block && eb == else_block then desc
      else If { label; typ; cond = c; if_block = ib; else_block = eb; logical }
  | TryTable { label; typ; catches; block = b } ->
      let b' = smart_block block b in
      if b' == b then desc else TryTable { label; typ; catches; block = b' }
  | Try { label; typ; block = b; catches; catch_all } ->
      let b' = smart_block block b in
      let ca =
        smart_map
          (fun ((t, l) as e) ->
            let l' = smart_block block l in
            if l' == l then e else (t, l'))
          catches
      in
      let call = smart_block_opt block catch_all in
      if b' == b && ca == catches && call == catch_all then desc
      else Try { label; typ; block = b'; catches = ca; catch_all = call }
  | TryCatch { label; typ; block = b; arms } ->
      let b' = smart_block block b in
      let arms' =
        smart_map
          (fun a ->
            let ab = smart_block block a.arm_body in
            if ab == a.arm_body then a else { a with arm_body = ab })
          arms
      in
      if b' == b && arms' == arms then desc
      else TryCatch { label; typ; block = b'; arms = arms' }
  | Dispatch { label; typ; index; cases; keys; default; arms } ->
      let i = instr index in
      let arms' =
        smart_map
          (fun ((l, b) as e) ->
            let b' = smart_block block b in
            if b' == b then e else (l, b'))
          arms
      in
      if i == index && arms' == arms then desc
      else
        Dispatch { label; typ; index = i; cases; keys; default; arms = arms' }
  | Match { label; typ; scrutinee; arms; default } ->
      let s = instr scrutinee in
      let arms' =
        smart_map
          (fun ((p, b) as e) ->
            let b' = smart_block block b in
            if b' == b then e else (p, b'))
          arms
      in
      let d = smart_block block default in
      if s == scrutinee && arms' == arms && d == default then desc
      else Match { label; typ; scrutinee = s; arms = arms'; default = d }
  | If_annotation { cond; then_body; else_body } ->
      let tb = smart_block block then_body
      and eb = smart_block_opt block else_body in
      if tb == then_body && eb == else_body then desc
      else If_annotation { cond; then_body = tb; else_body = eb }
  | Set (idx, op, v) ->
      let v' = instr v in
      if v' == v then desc else Set (idx, op, v')
  | Tee (idx, v) ->
      let v' = instr v in
      if v' == v then desc else Tee (idx, v')
  | Labelled (l, v) ->
      let v' = instr v in
      if v' == v then desc else Labelled (l, v')
  | Call (t, args) ->
      let t' = instr t and a' = smart_map instr args in
      if t' == t && a' == args then desc else Call (t', a')
  | TailCall (t, args) ->
      let t' = instr t and a' = smart_map instr args in
      if t' == t && a' == args then desc else TailCall (t', a')
  | Cast (v, t) ->
      let v' = instr v in
      if v' == v then desc else Cast (v', t)
  | CastDesc (v, t, d) ->
      let v' = instr v and d' = instr d in
      if v' == v && d' == d then desc else CastDesc (v', t, d')
  | Test (v, t) ->
      let v' = instr v in
      if v' == v then desc else Test (v', t)
  | NonNull v ->
      let v' = instr v in
      if v' == v then desc else NonNull v'
  | Struct (idx, fields) ->
      let f' =
        smart_map
          (fun ((i, v) as e) ->
            let v' = smart_opt instr v in
            if v' == v then e else (i, v'))
          fields
      in
      if f' == fields then desc else Struct (idx, f')
  | StructDesc (d, fields) ->
      let d' = instr d in
      let f' =
        smart_map
          (fun ((i, v) as e) ->
            let v' = smart_opt instr v in
            if v' == v then e else (i, v'))
          fields
      in
      if d' == d && f' == fields then desc else StructDesc (d', f')
  | StructDefaultDesc d ->
      let d' = instr d in
      if d' == d then desc else StructDefaultDesc d'
  | StructGet (v, idx) ->
      let v' = instr v in
      if v' == v then desc else StructGet (v', idx)
  | GetDescriptor v ->
      let v' = instr v in
      if v' == v then desc else GetDescriptor v'
  | StructSet (v, idx, w) ->
      let v' = instr v and w' = instr w in
      if v' == v && w' == w then desc else StructSet (v', idx, w')
  | Array (idx, len, init) ->
      let l' = instr len and i' = instr init in
      if l' == len && i' == init then desc else Array (idx, l', i')
  | ArrayDefault (idx, len) ->
      let l' = instr len in
      if l' == len then desc else ArrayDefault (idx, l')
  | ArrayFixed (idx, elems) ->
      let e' = smart_map instr elems in
      if e' == elems then desc else ArrayFixed (idx, e')
  | ArraySegment (idx, seg, off, len) ->
      let o' = instr off and l' = instr len in
      if o' == off && l' == len then desc else ArraySegment (idx, seg, o', l')
  | ArrayGet (arr, idx) ->
      let a' = instr arr and i' = instr idx in
      if a' == arr && i' == idx then desc else ArrayGet (a', i')
  | ArraySet (arr, idx, v) ->
      let a' = instr arr and i' = instr idx and v' = instr v in
      if a' == arr && i' == idx && v' == v then desc else ArraySet (a', i', v')
  | BinOp (op, l, r) ->
      let l' = instr l and r' = instr r in
      if l' == l && r' == r then desc else BinOp (op, l', r')
  | UnOp (op, v) ->
      let v' = instr v in
      if v' == v then desc else UnOp (op, v')
  | Let (bindings, body) ->
      let b' = smart_opt instr body in
      if b' == body then desc else Let (bindings, b')
  | Br (label, v) ->
      let v' = smart_opt instr v in
      if v' == v then desc else Br (label, v')
  | Br_if (label, v) ->
      let v' = instr v in
      if v' == v then desc else Br_if (label, v')
  | Br_table (labels, keys, v) ->
      let v' = instr v in
      if v' == v then desc else Br_table (labels, keys, v')
  | Br_on_null (label, v) ->
      let v' = instr v in
      if v' == v then desc else Br_on_null (label, v')
  | Br_on_non_null (label, v) ->
      let v' = instr v in
      if v' == v then desc else Br_on_non_null (label, v')
  | Br_on_cast (label, t, v) ->
      let v' = instr v in
      if v' == v then desc else Br_on_cast (label, t, v')
  | Br_on_cast_fail (label, t, v) ->
      let v' = instr v in
      if v' == v then desc else Br_on_cast_fail (label, t, v')
  | Br_on_cast_desc_eq (label, t, v, d) ->
      let v' = instr v and d' = instr d in
      if v' == v && d' == d then desc else Br_on_cast_desc_eq (label, t, v', d')
  | Br_on_cast_desc_eq_fail (label, t, v, d) ->
      let v' = instr v and d' = instr d in
      if v' == v && d' == d then desc
      else Br_on_cast_desc_eq_fail (label, t, v', d')
  | Throw (idx, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else Throw (idx, a')
  | ThrowRef v ->
      let v' = instr v in
      if v' == v then desc else ThrowRef v'
  | ContNew (ct, v) ->
      let v' = instr v in
      if v' == v then desc else ContNew (ct, v')
  | ContBind (src, dst, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else ContBind (src, dst, a')
  | Suspend (tag, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else Suspend (tag, a')
  | Resume (ct, handlers, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else Resume (ct, handlers, a')
  | ResumeThrow (ct, tag, handlers, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else ResumeThrow (ct, tag, handlers, a')
  | ResumeThrowRef (ct, handlers, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else ResumeThrowRef (ct, handlers, a')
  | Switch (ct, tag, args) ->
      let a' = smart_map instr args in
      if a' == args then desc else Switch (ct, tag, a')
  | On (i, h) ->
      let i' = instr i in
      if i' == i then desc else On (i', h)
  | Return v ->
      let v' = smart_opt instr v in
      if v' == v then desc else Return v'
  | Sequence instrs ->
      let i' = smart_map instr instrs in
      if i' == instrs then desc else Sequence i'
  | Select (cond, t, e) ->
      let c' = instr cond and t' = instr t and e' = instr e in
      if c' == cond && t' == t && e' == e then desc else Select (c', t', e')
  | ( Unreachable | Nop | Hole | Null | Get _ | Path _ | Char _ | String _
    | Int _ | Float _ | StructDefault _ | Fallthrough ) as leaf ->
      leaf

(* The instructions immediately nested within [i] (its operands and block
   bodies), in no particular evaluation order. A punned struct field ([None]) is
   a leaf and contributes nothing. *)
let sub_instrs (i : _ Ast.instr) =
  match i.desc with
  | Block { block; _ } | Loop { block; _ } | TryTable { block; _ } -> block.desc
  | While { cond; step; block; _ } -> (cond :: Option.to_list step) @ block.desc
  | If { cond; if_block; else_block; _ } ->
      (cond :: if_block.desc)
      @ Option.fold ~none:[] ~some:(fun b -> b.Annot.desc) else_block
  | Try { block; catches; catch_all; _ } ->
      block.desc
      @ List.concat_map (fun (_, b) -> b.Annot.desc) catches
      @ Option.fold ~none:[] ~some:(fun b -> b.Annot.desc) catch_all
  | TryCatch { block; arms; _ } ->
      block.desc @ List.concat_map (fun a -> a.arm_body.desc) arms
  | If_annotation { then_body; else_body; _ } -> (
      then_body.desc @ match else_body with Some b -> b.desc | None -> [])
  | Sequence l | ArrayFixed (_, l) -> l
  | Dispatch { index; arms; _ } ->
      index :: List.concat_map (fun (_, b) -> b.Annot.desc) arms
  | Match { scrutinee; arms; default; _ } ->
      (scrutinee :: List.concat_map (fun (_, b) -> b.Annot.desc) arms)
      @ default.desc
  | ContBind (_, _, l)
  | Suspend (_, l)
  | Resume (_, _, l)
  | ResumeThrow (_, _, _, l)
  | ResumeThrowRef (_, _, l)
  | Switch (_, _, l)
  | Throw (_, l) ->
      l
  | Call (a, l) | TailCall (a, l) -> a :: l
  | Struct (_, l) -> List.filter_map snd l
  | StructDesc (d, l) -> List.filter_map snd l @ [ d ]
  | CastDesc (a, _, b)
  | Br_on_cast_desc_eq (_, _, a, b)
  | Br_on_cast_desc_eq_fail (_, _, a, b)
  | BinOp (_, a, b)
  | Array (_, a, b)
  | ArraySegment (_, _, a, b)
  | ArrayGet (a, b)
  | StructSet (a, _, b) ->
      [ a; b ]
  | ArraySet (a, b, c) | Select (a, b, c) -> [ a; b; c ]
  | Set (_, _, i)
  | Tee (_, i)
  | Labelled (_, i)
  | Cast (i, _)
  | Test (i, _)
  | NonNull i
  | UnOp (_, i)
  | StructGet (i, _)
  | GetDescriptor i
  | StructDefaultDesc i
  | ArrayDefault (_, i)
  | Br_if (_, i)
  | On (i, _)
  | Br_table (_, _, i)
  | Br_on_null (_, i)
  | Br_on_non_null (_, i)
  | Br_on_cast (_, _, i)
  | Br_on_cast_fail (_, _, i)
  | ThrowRef i
  | ContNew (_, i) ->
      [ i ]
  | Let (_, o) | Br (_, o) | Return o -> Option.to_list o
  | Unreachable | Nop | Hole | Null | Get _ | Path _ | Char _ | String _ | Int _
  | Float _ | StructDefault _ | Fallthrough ->
      []

let rec iter_instr f (i : _ instr) =
  f i;
  List.iter (iter_instr f) (sub_instrs i)

let max_dispatch_key = 65535

(* The keyed spelling of a sparse table (see the interface): the entries that do
   not go to the default, keyed by their index, when they are fewer than those
   that do, the last one is not the default, and its index fits in
   [max_dispatch_key]. *)
let sparse_keys cases (default : label) =
  let to_default (l : label) = l.desc = default.desc in
  let n = List.length cases in
  let gaps = List.length (List.filter to_default cases) in
  match List.rev cases with
  | last :: _
    when (not (to_default last)) && n <= max_dispatch_key + 1 && 2 * gaps > n ->
      Some
        (List.concat
           (List.mapi
              (fun k l ->
                if to_default l then []
                else [ (Key_int (no_loc (string_of_int k)), l) ])
              cases))
  | _ -> None

(* Whether a statement list, as written, can reach its end. Decided from the
   code alone, from its last statement, and conservative: [false] only when
   that statement certainly does not complete — a branch, [return], [become],
   [throw], [throw_ref], [unreachable], or an unlabelled [if]/[else], [do],
   [match], [dispatch] or [try] none of whose exits is reachable by the same
   test. A labelled construct may be left by a branch to its label, so it is
   taken to reach its end. The compiler, which puts a branch to the exit block
   at the end of every arm that reaches its end, and the decompiler, which
   removes it, must agree, so both use this test. *)
let rec reaches_end (l : _ instr list) =
  match List.rev l with [] -> true | last :: _ -> statement_reaches_end last

and statement_reaches_end (i : _ instr) =
  match i.desc with
  | Unreachable | Br _ | Br_table _ | Return _ | TailCall _ | Throw _
  | ThrowRef _ ->
      false
  | If { label = None; if_block; else_block = Some else_block; _ } ->
      reaches_end if_block.desc || reaches_end else_block.desc
  | Block { label = None; block; _ } -> reaches_end block.desc
  | Match { label = None; arms; default; _ } ->
      arms_reach_end
        (List.map (fun (_, b) -> b.Annot.desc) arms @ [ default.desc ])
  | Dispatch { label = None; arms; _ } ->
      arms_reach_end (List.map (fun (_, b) -> b.Annot.desc) arms)
  | TryCatch { label = None; block; arms; _ } ->
      reaches_end block.desc
      || arms_reach_end (List.map (fun a -> a.arm_body.desc) arms)
  | _ -> true

(* Whether one of the arms [bodies] of a construct leaves it by reaching its
   end: an arm other than the last one that does not end in [fallthrough;], or
   the last one. *)
and arms_reach_end bodies =
  match bodies with
  | [] -> false
  | [ last ] -> reaches_end last
  | body :: rest -> arm_exits body || arms_reach_end rest

(* Whether an arm, other than the last one, ends in [fallthrough;]. *)
and ends_in_fallthrough (body : _ instr list) =
  match List.rev body with { desc = Fallthrough; _ } :: _ -> true | _ -> false

(* Whether an arm, other than the last one, leaves its construct when it
   reaches its end, and so is lowered with a branch to the exit block. *)
and arm_exits body = (not (ends_in_fallthrough body)) && reaches_end body

let strip_fallthrough (body : _ instr list) =
  if ends_in_fallthrough body then List.rev (List.tl (List.rev body)) else body

(* Whether a [match] or [dispatch] needs an exit block around its nested
   blocks: when it has a label or a result type, or when one of its arms other
   than the last one ([bodies]) exits. *)
let needs_exit_block ~(label : label option) ~(typ : functype) bodies =
  Option.is_some label || typ.results <> [||] || List.exists arm_exits bodies

(* The statements an arm other than the last one lowers to: its body without
   the [fallthrough;] marker, or, when the arm exits and there is an exit
   block, [exit body] (by default the body followed by a branch to the exit
   block, which carries the values the arm leaves on the stack). *)
let arm_statements ~mk ~join ~exit (body : (_ instr list, location) annotated) =
  match join with
  | Some (j, _) when arm_exits body.desc -> (
      match exit with
      | Some f -> f body
      | None -> body.desc @ [ mk (Br (j, None)) ])
  | _ -> strip_fallthrough body.desc

(* The exit block [join] around [contents], when there is one. *)
let wrap_exit_block ~mk ~join contents =
  match join with
  | None -> contents
  | Some (j, typ) ->
      [ mk (Block { label = Some j; typ; block = no_loc contents }) ]

(* Lower a [dispatch] to the conventional dense-switch shape: one nested void
   block per case, the [br_table] in the innermost block, and each case body
   placed just after its block. Branching to case [cᵢ] exits its block and runs
   [cᵢ]'s body, then falls through into the enclosing cases.

   Arms are listed in fall-through order — the first arm innermost, falling
   through into the next, and so on — which is the reverse of the block nesting:
   the *last* arm is outermost and its body trails the whole structure (hence
   the result is an instruction *list*: the outermost block followed by that
   trailing body). So we build from the reversed arm list, outermost first.

   This is the exact inverse of {!Recover_dispatch}, so a recovered dispatch
   re-lowers to the original blocks byte-for-byte. Every synthesised block and
   the [br_table] carry [block_info]; the index and case bodies keep their own. *)
let lower_dispatch ?exit ~block_info ~join ~index ~cases ~default ~arms () =
  let mk desc : _ instr =
    { desc; info = block_info; hints = Wax_wasm.Hints.none; expected = Unset }
  in
  let void = { params = [||]; results = [||] } in
  let br = mk (Br_table (cases @ [ default ], None, index)) in
  let rec build = function
    | [ (c, _) ] ->
        (* innermost case block holds just the [br_table] *)
        mk (Block { label = Some c; typ = void; block = no_loc [ br ] })
    | (c, _) :: ((_, next_body) :: _ as rest) ->
        mk
          (Block
             {
               label = Some c;
               typ = void;
               block =
                 no_loc (build rest :: arm_statements ~mk ~join ~exit next_body);
             })
    | [] -> br
  in
  wrap_exit_block ~mk ~join
    (match List.rev arms with
    | [] -> [ br ]
    | (_, outer_body) :: _ as rev_arms -> build rev_arms :: outer_body.desc)

(* Label of the [loop] a label-less [while]/[do]-[while] lowers to during type
   checking. The [#] is not a Wax identifier character, so it can never clash
   with a source label nor be the target of a user [br], keeping the body's
   branches well resolved. (Wasm conversion instead resolves the label to a
   readable [loop]/[loopN] before lowering — that name is what reaches emitted
   Wat — so this synthetic one only ever labels the discarded type-check
   lowering; see [To_wasm].) *)
let synthetic_loop_label = "#loop"

(* Lower a structured [try] to the [try_table]-plus-block-ladder shape: one
   block per arm (the first arm innermost) plus the [join] block, the
   [try_table] innermost with one catch clause per arm branching to its arm's
   block, and each arm body as the trailing code just after its block — so an
   arm's completion falls into the next arm, and the last arm's falls out of
   the [join] as the try's value. The body's normal completion escapes past
   all arms with the one implicit [br 'join], carrying the try's value. Each
   arm block's result type is the arm's entry stack ([arm_types], the tag's
   payload plus the [&exn] for a [&] arm, filled by the typer). [join] is the
   try's own label when it has one. This is the exact inverse of
   {!Recover_trycatch} and is used by Wax-to-Wasm conversion (type checking
   types the structured node directly). *)
let lower_trycatch ~exit ~arm_info ~block_info ~join ~arm_labels ~typ ~block
    ~arms =
  let mk desc : _ instr =
    { desc; info = block_info; hints = Wax_wasm.Hints.none; expected = Unset }
  in
  (* Each arm but the last one ends in a branch to the join if it exits. *)
  let arms =
    let rec go = function
      | ([] | [ _ ]) as l -> l
      | arm :: rest ->
          {
            arm with
            arm_body =
              {
                arm.arm_body with
                desc =
                  arm_statements ~mk ~join:(Some (join, typ)) ~exit arm.arm_body;
              };
          }
          :: go rest
    in
    go arms
  in
  let catches =
    List.map2
      (fun l arm ->
        match (arm.arm_tag, arm.arm_ref) with
        | Some t, false -> Catch (t, l)
        | Some t, true -> CatchRef (t, l)
        | None, false -> CatchAll l
        | None, true -> CatchAllRef l)
      arm_labels arms
  in
  let trytable = mk (TryTable { label = None; typ; catches; block }) in
  let inner =
    if typ.results = [||] then [ trytable; mk (Br (join, None)) ]
    else [ mk (Br (join, Some trytable)) ]
  in
  let arm_binding_stmts (arm : _ trycatch_arm) =
    let params = match arm.arm_params with Some ps -> ps.desc | None -> [] in
    let ref_b = match arm.arm_ref_bind with Some b -> [ b ] | None -> [] in
    let bindings = params @ ref_b in
    if bindings = [] then []
    else
      let n_total = Array.length arm.arm_types in
      let n_bind = List.length bindings in
      let offset = n_total - n_bind in
      let decls =
        List.mapi
          (fun idx id_opt ->
            let ty =
              if offset + idx >= 0 && offset + idx < n_total then
                Some arm.arm_types.(offset + idx)
              else None
            in
            (id_opt, ty))
          bindings
      in
      [ mk (Let (decls, Some (mk Hole))) ]
  in
  (* [prev] is the arm whose body ends [inner], if any: the block holding it
     carries that arm's location when asked. *)
  let rec wrap ?prev inner labels arms =
    match (labels, arms) with
    | [], [] -> inner
    | l :: labels', arm :: arms' ->
        let blk =
          mk
            (Block
               {
                 label = Some l;
                 typ = { params = [||]; results = arm.arm_types };
                 block = no_loc inner;
               })
        in
        let blk =
          match (arm_info, prev) with
          | Some f, Some (p : _ trycatch_arm) ->
              { blk with info = f p.arm_body.info }
          | _ -> blk
        in
        wrap ~prev:arm
          (blk :: (arm_binding_stmts arm @ arm.arm_body.desc))
          labels' arms'
    | _ -> assert false
  in
  mk
    (Block
       { label = Some join; typ; block = no_loc (wrap inner arm_labels arms) })

(* Lower a leading-test [while C { B }] to ['L: loop { if C { B; br 'L; } }]:
   each iteration re-tests [C] and, while it holds, runs the body and branches
   back; a false test falls out of the loop. Exact inverse of the [while] case
   of {!Recover_loops}. *)
(* With a Zig-style continue-expression [step] the step must run at the end of
   every iteration, including when the body branches to the loop label
   ([continue]). When the loop is labelled — so a [continue] can target it — the
   body is wrapped in a block carrying the user's label: [br 'L] then exits the
   block, runs the step, and takes the back-edge, so a [continue] runs the step
   before re-testing. This uses one fresh loop label ([fresh_loop]) for the
   back-edge. An unlabelled stepped loop cannot be continued, so the step is
   simply appended to the body (byte-identical to a trailing-step [while]). *)
let logical_shape op (i : _ instr) =
  let value (e : _ instr) =
    match e.desc with
    | Int s ->
        let s = String.concat "" (String.split_on_char '_' s) in
        Int64.of_string_opt
          (if String.starts_with ~prefix:"0x" s then s else "0u" ^ s)
    | _ -> None
  in
  match i.desc with
  | If
      {
        label = None;
        typ = { params = [||]; results = [| I32 |] | [||] };
        cond;
        if_block = { desc = [ t ]; _ };
        else_block = Some { desc = [ e ]; _ };
        _;
      } -> (
      match (op, value t, value e) with
      | Logical_and, _, Some 0L -> Some (cond, t)
      | Logical_or, Some 1L, _ -> Some (cond, e)
      | _ -> None)
  | _ -> None

let lower_while ~block_info ~fresh_loop ~label ~cond ~step ~block =
  let mk desc : _ instr =
    { desc; info = block_info; hints = Wax_wasm.Hints.none; expected = Unset }
  in
  let void = { params = [||]; results = [||] } in
  let if_ cond body =
    mk
      (If
         {
           label = None;
           typ = void;
           cond;
           if_block = no_loc body;
           else_block = None;
           logical = None;
         })
  in
  match (step, label) with
  | Some step, Some blk_l ->
      let body_block =
        mk (Block { label = Some blk_l; typ = void; block = no_loc block })
      in
      [
        mk
          (Loop
             {
               label = Some fresh_loop;
               typ = void;
               block =
                 no_loc
                   [ if_ cond [ body_block; step; mk (Br (fresh_loop, None)) ] ];
             });
      ]
  | _ ->
      let l = Option.value label ~default:fresh_loop in
      let tail = Option.to_list step @ [ mk (Br (l, None)) ] in
      [
        mk
          (Loop
             {
               label = Some l;
               typ = void;
               block = no_loc [ if_ cond (block @ tail) ];
             });
      ]

(* Lower a [match] to the conventional nested type-test ladder that compilers
   emit (and that hand-written GC code uses): one nested block per arm, plus an
   outer void [escape] block. The scrutinee is evaluated *once* and threaded
   through a chain of [br_on_cast] (or [br_on_null] for a [null] arm) sitting in
   the innermost block — each test, on success, branches *out* to its arm's block
   carrying the narrowed value, and on failure leaves the (progressively
   narrowed) value for the next test. The first arm is innermost: branching to it
   exits one block and runs its body (placed just after the block), so arm [i]'s
   body sits in arm [i+1]'s block — and the last arm's body sits in the [escape]
   block.

   A bound cast arm binds its block's result ([let x = …]); an unbound cast arm
   drops it; a [null] arm's block is void. After every test fails the innermost
   block drops the final value and [br escape]s past all the arm bodies; the
   [default] then follows the (void) [escape] block as trailing code. So, as
   before, each arm body must leave the [match] (diverge) while the default /
   no-match path falls through after the [match] — and its stack effect (in
   particular, divergence) propagates, exactly as the trailing first-arm body
   does for {!lower_dispatch}.

   [labels] supplies [n+1] fresh block labels: one per arm (in order) then the
   [escape] label. This is the exact inverse of {!Recover_match}: a recovered
   match re-lowers to the original blocks. *)
let lower_match ?exit ~arm_info ~block_info ~join ~labels ~scrutinee ~arms
    ~(default : (_ instr list, location) Ast.annotated) () =
  let mk desc : _ instr =
    { desc; info = block_info; hints = Wax_wasm.Hints.none; expected = Unset }
  in
  (* The block a body [prev] ends: it carries [prev]'s location when asked. *)
  let mk_after (prev : (_ instr list, location) Ast.annotated) desc : _ instr =
    {
      (mk desc) with
      info = (match arm_info with Some f -> f prev.info | None -> block_info);
    }
  in
  let void = { params = [||]; results = [||] } in
  let res = function
    | MatchCast (_, rt) -> { params = [||]; results = [| Ref rt |] }
    | MatchNull -> void
  in
  (* Consume a wrapped block's result for arm [pat], then run [body]. *)
  let consume blk pat body =
    match pat with
    | MatchCast ((Some _ as bind), rt) ->
        mk (Let ([ (bind, Some (Ref rt)) ], Some blk)) :: body
    | MatchCast (None, _) -> mk (Let ([ (None, None) ], Some blk)) :: body
    | MatchNull -> blk :: body
  in
  wrap_exit_block ~mk ~join
  @@
  match arms with
  | [] -> default.desc
  | (p0, b0) :: rest_arms ->
      let rec unsnoc = function
        | [ x ] -> ([], x)
        | x :: r ->
            let init, last = unsnoc r in
            (x :: init, last)
        | [] -> assert false
      in
      let arm_labels, escape = unsnoc labels in
      let l0, rest_labels =
        match arm_labels with x :: r -> (x, r) | [] -> assert false
      in
      (* Threaded test chain (innermost operand the scrutinee, first test
         innermost): [br_on_cast L0; br_on_cast L1; …]. *)
      let chain =
        List.fold_left2
          (fun operand lbl (pat, _) ->
            match pat with
            | MatchCast (_, rt) -> mk (Br_on_cast (lbl, rt, operand))
            | MatchNull -> mk (Br_on_null (lbl, operand)))
          scrutinee arm_labels arms
      in
      (* Innermost block drops the final fall-through value then escapes; the
         default follows the [escape] block as trailing code. *)
      let inner =
        [ mk (Let ([ (None, None) ], Some chain)); mk (Br (escape, None)) ]
      in
      let block_l0 =
        mk (Block { label = Some l0; typ = res p0; block = no_loc inner })
      in
      (* Wrap outward: each block holds the previous block (its result consumed
         for the previous arm) followed by that arm's body. *)
      let rec wrap prev_block prev_pat (prev_body : (_, location) Ast.annotated)
          labels arms =
        match (labels, arms) with
        | [], [] ->
            mk_after prev_body
              (Block
                 {
                   label = Some escape;
                   typ = void;
                   block =
                     no_loc
                       (consume prev_block prev_pat
                          (arm_statements ~mk ~join ~exit prev_body));
                 })
            :: default.desc
        | lbl :: labels', (pat, body) :: arms' ->
            let blk =
              mk_after prev_body
                (Block
                   {
                     label = Some lbl;
                     typ = res pat;
                     block =
                       no_loc
                         (consume prev_block prev_pat
                            (arm_statements ~mk ~join ~exit prev_body));
                   })
            in
            wrap blk pat body labels' arms'
        | _ -> assert false
      in
      wrap block_l0 p0 b0 rest_labels rest_arms

(* The structural field walk shared by {!map_modulefield} — which maps the info
   type at every instruction — and {!map_modulefield_instr}, which rewrites the
   instructions themselves. [fi] is applied to each instruction ROOT the field
   holds (a function body's statements, an initializer, a segment offset) and owns
   the recursion into that root's own operands. A field's ATTRIBUTES are not
   touched: an attribute value is always location-annotated, whatever the field's
   info type. *)
let rec map_modulefield_gen fi field =
  match field with
  | Type t -> Type t
  | Type_alias r -> Type_alias r
  | Module_annotation a -> Module_annotation a
  (* Imports carry no instructions, so the info type is free to change. *)
  | Import { module_; decl } -> Import { module_; decl }
  | Import_group { module_; decls } -> Import_group { module_; decls }
  | Tag t -> Tag t
  | Func ({ body = s, instrs; _ } as func) ->
      Func { func with body = (s, List.map fi instrs) }
  | Global g -> Global { g with def = fi g.def }
  | Memory m ->
      Memory
        {
          m with
          data = List.map (fun d -> { d with offset = fi d.offset }) m.data;
        }
  | Data ({ mode; _ } as d) ->
      Data
        {
          d with
          mode =
            (match mode with
            | Passive -> Passive
            | Active (mem, off) -> Active (mem, fi off));
        }
  | Table ({ init; _ } as t) -> Table { t with init = Option.map fi init }
  | Elem ({ mode; init; _ } as e) ->
      Elem
        {
          e with
          mode =
            (match mode with
            | EPassive -> EPassive
            | EActive (tab, off) -> EActive (tab, fi off));
          init = List.map fi init;
        }
  | Conditional { cond; then_fields; else_fields } ->
      let map_fields b =
        {
          b with
          Annot.desc =
            List.map
              (fun (a : (_ modulefield, location) Ast.annotated) ->
                { a with desc = map_modulefield_gen fi a.desc })
              b.Annot.desc;
        }
      in
      Conditional
        {
          cond;
          then_fields = map_fields then_fields;
          else_fields = Option.map map_fields else_fields;
        }

let map_modulefield f field = map_modulefield_gen (map_instr f) field
let map_modulefield_instr fi field = map_modulefield_gen fi field

let rec iter_fields f l =
  List.iter
    (fun (field : (_ modulefield, location) Ast.annotated) ->
      f field;
      match field.desc with
      | Conditional { then_fields; else_fields; _ } ->
          iter_fields f then_fields.desc;
          Option.iter (fun b -> iter_fields f b.Annot.desc) else_fields
      | _ -> ())
    l

let field_roots (field : _ modulefield) =
  match field with
  | Func { body = _, instrs; _ } -> instrs
  | Global { def; _ } -> [ def ]
  | Memory { data; _ } -> List.map (fun d -> d.offset) data
  | Data { mode = Active (_, off); _ } -> [ off ]
  | Table { init; _ } -> Option.to_list init
  | Elem { mode; init; _ } -> (
      init @ match mode with EActive (_, off) -> [ off ] | EPassive -> [])
  (* No instructions of their own; a [Conditional]'s nested fields are reached
     through the field walk, not through its roots. *)
  | Data { mode = Passive; _ }
  | Type _ | Type_alias _ | Tag _ | Import _ | Import_group _
  | Module_annotation _ | Conditional _ ->
      []

let iter_module_instr f m =
  iter_fields (fun field -> List.iter (iter_instr f) (field_roots field.desc)) m

(* The precedence class of a binary operator. Shared by the [precedence] lint
   (see [Typing.lint_precedence]) and the Wax printer (see [Output]), so the
   parentheses the printer adds match exactly the mixes the lint would flag. *)
type binop_kind = [ `Shift | `Arith | `Bitwise | `Comparison ]

let binop_kind : Ast.binop -> binop_kind = function
  | Shl | Shr _ -> `Shift
  | Add | Sub | Mul | Div _ | Rem _ -> `Arith
  | And | Or | Xor -> `Bitwise
  | Eq | Ne | Lt _ | Gt _ | Le _ | Ge _ -> `Comparison

(* Whether a binary operator of kind [outer] applied to an operand that is
   itself a binary operator of kind [inner] is a precedence footgun: a shift
   mixed with arithmetic, or a comparison mixed with a bitwise operator. In such
   a mix the inner (operand) operator is the tighter-binding one, and a reader
   coming from C (whose table differs — see docs/src/language.md) may misgroup
   it. The relation is symmetric. *)
let confusing_precedence (outer : binop_kind) (inner : binop_kind) =
  match (outer, inner) with
  | `Shift, `Arith | `Arith, `Shift -> true
  | `Comparison, `Bitwise | `Bitwise, `Comparison -> true
  | _ -> false

(* The name an imported entity is bound to in Wasm: the name-only
   [#[import = "name"]] override if present, else the Wax name [id]. *)
let import_name (decl : import_decl) =
  let override =
    List.find_map
      (fun (a : attribute) ->
        if a.attr_name <> "import" then None
        else
          match a.attr_value with
          | Some { desc = String (_, s); info; _ } -> Some { desc = s; info }
          | _ -> None)
      decl.attributes
  in
  Option.value override ~default:decl.id
