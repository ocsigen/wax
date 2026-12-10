open Ast
open Infer
open Typing_env

(* The diagnostics the lint checks emit. Kept with their emitters (rather than in
   the typer's [Error] module) since these warnings fire only from this pass; the
   message-building combinators are the same trivial [Wax_utils.Message] aliases
   the typer's [Error] uses. *)
module Error = struct
  open Wax_utils

  let text = Message.text
  let ( ++ ) = Message.( ++ )
  let ( ^^ ) = Message.( ^^ )

  let warn ?warning ?universal ?hint ?edit ?related context ~location message =
    if not (Wax_utils.Diagnostic.in_recovery context) then
      Diagnostic.report context ~location ~severity:Warning ?warning ?universal
        ?hint ?edit ?related ~message ()

  (* An operation with no effect on its result, or a constant result. *)
  let redundant_operation context ~location message =
    warn ~warning:Wax_utils.Warning.Redundant_operation ~universal:true context
      ~location message

  (* A shift whose constant count is at least the operand's bit width. Wasm
     shifts mask the count modulo the width, so the result is very likely not
     what was intended. *)
  (* [count] is the shift count as an unsigned 64-bit value (a hex literal such
     as [0xffff_ffff_ffff_ffff] is a large positive count, not [-1]), so print
     and reduce it unsigned. *)
  let shift_overflow context ~location ~width count =
    warn ~warning:Wax_utils.Warning.Shift_overflow ~universal:true context
      ~location
      ~hint:
        ((text "Wasm masks the count modulo" ++ Message.int width)
        ^^ text "," ++ text "shifting by"
           ++ Message.uint64 (Int64.unsigned_rem count (Int64.of_int width))
           ++ text "instead.")
      (text "The shift count" ++ Message.uint64 count
       ++ text "is at least the operand width ("
      ^^ Message.int width ^^ text " bits).")

  (* An integer division or remainder by a constant zero: it always traps. *)
  let division_by_zero context ~location =
    warn ~warning:Wax_utils.Warning.Constant_trap ~universal:true context
      ~location
      (text "This integer division or remainder by zero always traps.")

  (* A comparison whose result does not depend on its variable operand. *)
  let tautological_comparison context ~location ~value =
    warn ~warning:Wax_utils.Warning.Tautological_comparison ~universal:true
      context ~location
      ((text "This comparison is always" ++ Message.bool value) ^^ text ".")

  (* A branch, loop, or [select] condition that is a constant. *)
  let constant_condition context ~location ~value =
    warn ~warning:Wax_utils.Warning.Constant_condition ~universal:true context
      ~location
      ((text "This condition is always" ++ Message.bool value) ^^ text ".")

  (* A side-effect-free expression whose result is computed and then dropped. *)
  let unused_result context ~location =
    warn ~warning:Wax_utils.Warning.Unused_result ~universal:true context
      ~location
      (text
         "The result of this expression is discarded, and computing it has no \
          effect.")

  (* A trapping float-to-integer conversion of a constant that lies outside the
     target type's range (or is NaN/infinite): it always traps. *)
  let conversion_out_of_range context ~location =
    warn ~warning:Wax_utils.Warning.Constant_trap ~universal:true context
      ~location
      (text
         "This conversion always traps: the constant is out of the target \
          type's range.")

  (* A trapping or effectful operation inside a branch of a [?:]. Because [?:]
     compiles to a [select], which evaluates both branches, the operation runs
     even when the condition selects the other branch — unlike the [?:] of most
     languages, which is lazy. [select] points at the whole [?:]. *)
  let eager_select context ~location ~select =
    warn ~warning:Wax_utils.Warning.Eager_select ~universal:true context
      ~location
      ~related:
        [
          {
            Wax_utils.Diagnostic.location = select;
            message =
              text
                "This '?:' evaluates both branches (it compiles to a 'select').";
          };
        ]
      ~hint:(text "Use an 'if' expression to evaluate only the chosen branch.")
      (text
         "This operation is evaluated even when the condition selects the \
          other branch.")

  (* A [?:] condition whose side effects interact with a branch: [select]
     evaluates both branches before the condition, so the branch reads the
     pre-condition value. [location] is the condition, [read] the branch read. *)
  let select_condition_order context ~location ~read =
    warn ~warning:Wax_utils.Warning.Eager_select ~universal:true context
      ~location
      ~related:
        [
          {
            Wax_utils.Diagnostic.location = read;
            message = text "This value is read before the condition runs.";
          };
        ]
      ~hint:(text "Use an 'if' expression to evaluate the condition first.")
      (text
         "This condition is evaluated after both branches of '?:' (it compiles \
          to a 'select').")

  (* Two operators whose relative precedence is easy to misremember are mixed
     without parentheses (see {!lint_precedence}). [location] is the outer
     operator, [inner] the tighter-binding one; the [kind]s name the two
     operator classes ("shift", "arithmetic", "comparison", "bitwise"). *)
  let precedence ?edit context ~location ~inner ~outer_kind ~inner_kind =
    warn ?edit ~warning:Wax_utils.Warning.Precedence ~universal:true context
      ~location
      ~related:
        [
          {
            Wax_utils.Diagnostic.location = inner;
            message =
              text "This" ++ text inner_kind
              ++ text "operator binds tighter than the"
              ++ text outer_kind ++ text "operator.";
          };
        ]
      ~hint:(text "Add parentheses to make the grouping explicit.")
      (text "Operator precedence here is easy to misread.")

  (* An arm of a [match] or [try] that can finish, and so runs on into the
     code of the next arm. [location] is the arm's closing brace, [next] the
     next arm's body. *)
  let arm_fallthrough context ~location ~next ~construct =
    warn ~warning:Wax_utils.Warning.Arm_fallthrough ~universal:true context
      ~location
      ~related:
        [
          {
            Wax_utils.Diagnostic.location = next;
            message = text "This next arm then runs too.";
          };
        ]
      ~hint:
        (match construct with
        | `Match ->
            text
              "To leave the 'match' instead, end the arm with 'return', or put \
               the 'match' in a labelled 'do' block and end the arm with a \
               branch to that label."
        | `Try ->
            text
              "To leave the 'try' instead, end the arm with 'return', or give \
               the 'try' a label and end the arm with a branch to it.")
      (text "This arm can finish, and then runs on into the next arm.")

  (* A condition [a & b] whose operand [value] can be any number while the
     other is a test (0 or 1): only the lowest bit of [value] counts.
     [location] is the [&]. *)
  let bitwise_condition context ~location ~value ~value_text =
    warn ~warning:Wax_utils.Warning.Bitwise_condition ~universal:true context
      ~location
      ~related:
        [
          {
            Wax_utils.Diagnostic.location = value;
            message = text "This value can be any number.";
          };
        ]
      ~hint:
        (text "Compare the value with 0, so that both sides are tests:"
         ++ Message.code ("(" ^ Option.value value_text ~default:"x" ^ " != 0)")
        ^^ (text ". Or write" ++ Message.code "&&")
        ^^ text
             ", which takes any non-zero value as true, and evaluates its \
              right side only when the left side is true.")
      (text
         "This '&' combines a test, which is 0 or 1, with a value that can be \
          any number, so only the lowest bit of that value counts.")

  (* A field or array access through a nullable reference. Mirrors the Wasm
     validator's [Error.nullable_access]. *)
  let nullable_access context ~location =
    warn ~warning:Wax_utils.Warning.Nullable_access ~universal:true context
      ~location
      ~hint:
        (text "Write" ++ Message.code "r!"
         ++ text
              "to make the check explicit, or get a non-nullable reference \
               first, with a"
         ++ Message.code "match" ++ text "or" ++ Message.code "br_on_null"
        ^^ text ".")
      (text "This access traps if the reference is null.")

  (* An operand evaluated after another although written before it (a call's
     function reference, table index or continuation; a struct or branch
     descriptor; or a struct field written out of declared order) when it has a
     side effect and the earlier-evaluated operand has one or may trap.
     [location] is the late operand, [arg] the earlier-evaluated one. *)
  let call_order ?(kind = `Call) context ~location ~arg =
    let primary, related_msg =
      match kind with
      | `Call ->
          ( "This expression is evaluated after the call's arguments, although \
             it is written before them.",
            "This argument is evaluated first." )
      | `Struct_desc ->
          ( "This descriptor is evaluated after the struct's fields, although \
             it is written before them.",
            "This field is evaluated first." )
      | `Branch_desc ->
          ( "This descriptor is evaluated after the tested value, although it \
             is written before it.",
            "This value is evaluated first." )
      | `Struct_fields ->
          ( "This field is evaluated after an earlier-declared field, although \
             it is written before it.",
            "This field is evaluated first." )
    in
    warn ~warning:Wax_utils.Warning.Call_order ~universal:true context ~location
      ~related:
        [ { Wax_utils.Diagnostic.location = arg; message = text related_msg } ]
      ~hint:
        (text
           "If the order matters, compute this expression first and bind it \
            with 'let'.")
      (text primary)

  (* A [loop] that no branch targets: it runs its body once. *)
  let loop_runs_once context ~location ~labelled =
    warn ~warning:Wax_utils.Warning.Loop_runs_once ~universal:true context
      ~location
      ~hint:
        (text
           (if labelled then
              "To repeat it, branch to its label from the body. For a block \
               that runs once, write 'do'."
            else
              "To repeat it, give it a label and branch to that label from the \
               body. For a block that runs once, write 'do'."))
      (text "This loop runs only once: nothing branches back to its start.")
end

(* Whether a statement sequence can finish normally, read from its shape. Only
   [Completes] and [Diverges] are certain; anything that depends on branches
   the shape does not settle (a loop, a labelled block, a nested [match]) is
   [Unsure], and the fall-through lint then stays quiet. *)
type completion = Completes | Diverges | Unsure

let rec sequence_completion (l : _ Ast.instr list) =
  let rec go = function
    | [] -> Completes
    | [ i ] -> statement_completion i
    | i :: rest -> (
        match statement_completion i with
        | Diverges -> Diverges
        | Completes | Unsure -> go rest)
  in
  go l

and statement_completion (i : _ Ast.instr) =
  match i.desc with
  | Unreachable | Br _ | Br_table _ | Return _ | TailCall _ | Throw _
  | ThrowRef _ ->
      Diverges
  | If { else_block = None; _ } -> Completes
  | If { if_block; else_block = Some else_block; _ } -> (
      match
        (sequence_completion if_block.desc, sequence_completion else_block.desc)
      with
      | Diverges, Diverges -> Diverges
      | Completes, _ | _, Completes -> Completes
      | _ -> Unsure)
  | Block { label = None; block; _ } -> sequence_completion block.desc
  | Sequence l -> sequence_completion l
  | Block { label = Some _; block; _ } -> (
      match sequence_completion block.desc with
      | Completes -> Completes
      | Diverges | Unsure -> Unsure)
  | Loop _ | While _ | Match _ | Dispatch _ | TryCatch _ | Try _ | TryTable _
  | Labelled _ | If_annotation _ ->
      Unsure
  | _ -> Completes

let report_loop_runs_once ctx ~location =
  Error.loop_runs_once ctx.diagnostics ~location ~labelled:true

let is_pure_unary_method = function
  | "clz" | "ctz" | "popcnt" | "extend8_s" | "extend16_s" | "abs" | "ceil"
  | "floor" | "trunc" | "nearest" | "sqrt" | "to_bits" | "from_bits" ->
      true
  | _ -> false

let is_pure_binary_method = function
  | "rotl" | "rotr" | "min" | "max" | "copysign" -> true
  | _ -> false

(* Whether a cast is total (never traps), so discarding its result is pointless.
   A float-to-int conversion written with [as] saturates ([trunc_sat]), and every
   numeric widen/narrow/convert is total; the trapping [trunc] is a method
   ([f.trunc_i32_s()]), not a cast. A reference
   cast ([as &T]) may trap and is conservatively treated as non-total (the
   never-trapping [extern.convert_any] is spelled the same way but not
   distinguished here). Mirrors the Wasm validator's [classify]. *)
let rec cast_is_total ctx = function
  | Ast.Signedtype _ -> true
  | Valtype (I32 | I64 | F32 | F64) -> true
  (* An alias, as the type it stands for; one that stands for none (an error,
     already reported) is taken to be a reference type, which may trap. *)
  | Valtype (Alias _ as t) -> (
      match unalias ctx.type_context t with
      | Alias _ -> false
      | t -> cast_is_total ctx (Valtype t))
  | Valtype (V128 | Ref _) | Functype _ -> false
  (* An ascription is a static assertion; nothing to trap. *)
  | Ascribed _ -> true

let rec is_effectless ctx (e : _ Ast.instr) =
  (* A field value; the punning shorthand [{x}] reads a local/global. *)
  let field (_, v) =
    match v with Some e -> is_effectless ctx e | None -> true
  in
  match e.desc with
  | Get _ | Int _ | Float _ | Char _ | String _ | Null | StructDefault _ -> true
  | UnOp (_, a) -> is_effectless ctx a
  | Call ({ desc = StructGet (recv, m); _ }, [])
    when is_pure_unary_method m.desc ->
      is_effectless ctx recv
  | Call ({ desc = StructGet (recv, m); _ }, [ a ])
    when is_pure_binary_method m.desc ->
      is_effectless ctx recv && is_effectless ctx a
  (* A SIMD vector method on a value ([v.add_i32x4(w)], [v.trunc_sat_f32x4_u()]):
     every vector op is pure and non-trapping (the trapping SIMD accesses are the
     [mem.]-path loads/stores, classified separately by [Simd.mem_method]). *)
  | Call ({ desc = StructGet (recv, m); _ }, args)
    when Wax_wasm.Simd.classify m.desc <> None ->
      is_effectless ctx recv && List.for_all (is_effectless ctx) args
  (* A [v128::…] SIMD constructor or vector op ([v128::i8x16(…)], a lane build)
     is effect-free and non-trapping when its operands are — the trapping SIMD
     memory accesses use the [mem.] path, not [v128::]. *)
  | Call ({ desc = Path ({ desc = "v128"; _ }, _); _ }, args) ->
      List.for_all (is_effectless ctx) args
  (* [memory.size] / [table.size] ([m.size()]) reads the current size: pure and
     non-trapping, unlike the effectful grow/fill/copy/init on the same path. *)
  | Call
      ({ desc = StructGet ({ desc = Get _; _ }, { desc = "size"; _ }); _ }, [])
    ->
      true
  (* A typed null [null as &?t] is [ref.null] (a constant), not a trapping ref
     cast, so it is effect-free like a bare [null]. *)
  | Cast ({ desc = Null; _ }, Valtype (Ref { nullable = true; _ })) -> true
  | Cast (a, ct) when cast_is_total ctx ct -> is_effectless ctx a
  | BinOp ({ desc = Div _ | Rem _; _ }, _, _) -> false
  | BinOp (_, a, b) -> is_effectless ctx a && is_effectless ctx b
  | Select (a, b, c) ->
      is_effectless ctx a && is_effectless ctx b && is_effectless ctx c
  | Test (a, _) -> is_effectless ctx a
  | Struct (_, fields) -> List.for_all field fields
  | StructDesc (d, fields) -> is_effectless ctx d && List.for_all field fields
  | StructDefaultDesc d -> is_effectless ctx d
  | Array (_, elt, len) -> is_effectless ctx elt && is_effectless ctx len
  | ArrayDefault (_, len) -> is_effectless ctx len
  | ArrayFixed (_, elts) -> List.for_all (is_effectless ctx) elts
  | Labelled (_, e) -> is_effectless ctx e
  | _ -> false

(* Accumulate into [acc] the local names assigned ([Set]/[Tee] targets) anywhere
   in [i], recursing through every sub-instruction. Mirrors the case coverage of
   {!Sink_let.occurs}: only [Set]/[Tee] write a local, every other case just
   recurses. A drop ([_ = e], an anonymous [Let]) names no local, so it just
   recurses via the [Let] case. Wasm-derived locals are uniquely named within a
   function, so the
   resulting by-name set is exact; a stray name collision could only keep an
   annotation, never wrongly drop one. *)
let reads_only_method (meth : Ast.ident) =
  let m = meth.desc in
  is_pure_unary_method m || is_pure_binary_method m || m = "length"
  || m = "size"
  || String.starts_with ~prefix:"load" m
  || String.starts_with ~prefix:"atomic_load" m

(* Whether [e] calls something or assigns, so that running it earlier or later
   can be observed. A method that only computes or reads ([x.clz()],
   [m.load8(p)], [a.length()]) and a qualified intrinsic do not count. *)
let has_side_effect (e : _ Ast.instr) =
  let found = ref false in
  Ast_utils.iter_instr
    (fun (x : _ Ast.instr) ->
      match x.desc with
      | Call ({ desc = StructGet (_, meth); _ }, _)
        when reads_only_method meth || Wax_wasm.Simd.classify meth.desc <> None
        ->
          ()
      (* A qualified intrinsic ([k::new(f)], [v128::splat(x)], [i64::add128])
         only computes or allocates. *)
      | Call ({ desc = Path _; _ }, _) -> ()
      | Call _ | TailCall _ | Set _ | Tee _ | StructSet _ | ArraySet _ | Throw _
      | ThrowRef _ ->
          found := true
      | _ -> ())
    e;
  !found

(* Whether [e] may invoke a function or switch stacks (and therefore mutate a
   mutable global). Built-in value, SIMD, memory, table and array methods do
   not call user code and cannot mutate globals. *)
let may_call (e : _ Ast.instr) =
  let non_calling_method (meth : Ast.ident) =
    let m = meth.desc in
    reads_only_method meth
    || Wax_wasm.Simd.classify m <> None
    || m = "trunc_i32_s" || m = "trunc_i32_u" || m = "trunc_i64_s"
    || m = "trunc_i64_u" || m = "grow" || m = "fill" || m = "copy" || m = "drop"
    || String.starts_with ~prefix:"store" m
    || String.starts_with ~prefix:"init" m
    || String.starts_with ~prefix:"atomic_" m
  in
  let found = ref false in
  Ast_utils.iter_instr
    (fun (x : _ Ast.instr) ->
      match x.desc with
      | Call ({ desc = StructGet (_, meth); _ }, _) when non_calling_method meth
        ->
          ()
      | Call ({ desc = Path _; _ }, _) -> ()
      | Call _ | TailCall _ | Resume _ | ResumeThrow _ | ResumeThrowRef _
      | Switch _ | Suspend _ ->
          found := true
      | _ -> ())
    e;
  !found

(* An operand evaluated after [args] although written before them (a function
   reference, a table index, a continuation, a descriptor): report it when
   [late] has a side effect and an earlier-evaluated operand has one or may
   trap, the case where the order can be observed. *)
let lint_late_operand ?(kind = `Call) ctx ~late args =
  if ctx.warn_unused && has_side_effect late then
    match List.find_opt (fun a -> not (is_effectless ctx a)) args with
    | Some (arg : _ Ast.instr) ->
        Error.call_order ~kind ctx.diagnostics ~location:late.info ~arg:arg.info
    | None -> ()

let lint_call_order ctx ~late args =
  lint_late_operand ~kind:`Call ctx ~late args

(* Given a struct literal's explicit field expressions in the type's declared
   (evaluation) order: report any expression with a side effect that was written
   before an earlier-declared field that has a side effect or may trap. *)
let lint_struct_field_order ctx ordered_fields =
  if ctx.warn_unused then
    let rec go earlier = function
      | [] -> ()
      | (f : location Ast.instr) :: rest ->
          (if has_side_effect f then
             match
               List.find_opt
                 (fun (e : location Ast.instr) ->
                   is_source f.info && is_source e.info
                   && f.info.loc_start.pos_cnum < e.info.loc_start.pos_cnum
                   && not (is_effectless ctx e))
                 earlier
             with
             | Some e ->
                 Error.call_order ~kind:`Struct_fields ctx.diagnostics
                   ~location:f.info ~arg:e.info
             | None -> ());
          go (earlier @ [ f ]) rest
    in
    go [] ordered_fields

let rec collect_assigned_locals acc i =
  match i.desc with
  | Set (id, _, e) | Tee (id, e) ->
      collect_assigned_locals (StringSet.add id.desc acc) e
  | Block { block; _ } | Loop { block; _ } | TryTable { block; _ } ->
      collect_assigned_locals_list acc block.desc
  | While { cond; step; block; _ } ->
      let acc = collect_assigned_locals acc cond in
      let acc =
        Option.fold ~none:acc ~some:(collect_assigned_locals acc) step
      in
      collect_assigned_locals_list acc block.desc
  | If { cond; if_block; else_block; _ } ->
      let acc =
        collect_assigned_locals_list
          (collect_assigned_locals acc cond)
          if_block.desc
      in
      Option.fold ~none:acc
        ~some:(fun b -> collect_assigned_locals_list acc b.Annot.desc)
        else_block
  | Try { block; catches; catch_all; _ } ->
      let acc = collect_assigned_locals_list acc block.desc in
      let acc =
        List.fold_left
          (fun acc (_, b) -> collect_assigned_locals_list acc b.Annot.desc)
          acc catches
      in
      Option.fold ~none:acc
        ~some:(fun b -> collect_assigned_locals_list acc b.Annot.desc)
        catch_all
  | TryCatch { block; arms; _ } ->
      let acc = collect_assigned_locals_list acc block.desc in
      List.fold_left
        (fun acc a -> collect_assigned_locals_list acc a.arm_body.desc)
        acc arms
  | Call (t, args) | TailCall (t, args) ->
      collect_assigned_locals_list (collect_assigned_locals acc t) args
  | Cast (e, _)
  | Test (e, _)
  | NonNull e
  | StructGet (e, _)
  | GetDescriptor e
  | StructDefaultDesc e
  | UnOp (_, e)
  | Br_if (_, e)
  | On (e, _)
  | Labelled (_, e)
  | Br_table (_, _, e)
  | Br_on_null (_, e)
  | Br_on_non_null (_, e)
  | Br_on_cast (_, _, e)
  | Br_on_cast_fail (_, _, e)
  | ThrowRef e
  | ArrayDefault (_, e)
  | ContNew (_, e) ->
      collect_assigned_locals acc e
  (* A punned field ([None]) is a [Get] and assigns nothing. *)
  | Struct (_, fields) ->
      List.fold_left
        (fun acc (_, e) ->
          Option.fold ~none:acc ~some:(collect_assigned_locals acc) e)
        acc fields
  | StructDesc (d, fields) ->
      List.fold_left
        (fun acc (_, e) ->
          Option.fold ~none:acc ~some:(collect_assigned_locals acc) e)
        (collect_assigned_locals acc d)
        fields
  | CastDesc (e1, _, e2)
  | Br_on_cast_desc_eq (_, _, e1, e2)
  | Br_on_cast_desc_eq_fail (_, _, e1, e2)
  | StructSet (e1, _, e2)
  | Array (_, e1, e2)
  | ArraySegment (_, _, e1, e2)
  | ArrayGet (e1, e2)
  | BinOp (_, e1, e2) ->
      collect_assigned_locals (collect_assigned_locals acc e1) e2
  | ArraySet (e1, e2, e3) | Select (e1, e2, e3) ->
      collect_assigned_locals
        (collect_assigned_locals (collect_assigned_locals acc e1) e2)
        e3
  | ArrayFixed (_, l)
  | ContBind (_, _, l)
  | Suspend (_, l)
  | Resume (_, _, l)
  | ResumeThrow (_, _, _, l)
  | ResumeThrowRef (_, _, l)
  | Switch (_, _, l)
  | Throw (_, l)
  | Sequence l ->
      collect_assigned_locals_list acc l
  | Dispatch { index; arms; _ } ->
      List.fold_left
        (fun acc (_, (b : (_ instr list, _) Ast.annotated)) ->
          collect_assigned_locals_list acc b.desc)
        (collect_assigned_locals acc index)
        arms
  | Match { scrutinee; arms; default } ->
      let acc = collect_assigned_locals acc scrutinee in
      let acc =
        List.fold_left
          (fun acc (_, b) -> collect_assigned_locals_list acc b.Annot.desc)
          acc arms
      in
      collect_assigned_locals_list acc default.desc
  | Let (_, body) -> collect_assigned_locals_opt acc body
  | Br (_, o) | Return o -> collect_assigned_locals_opt acc o
  | If_annotation { then_body; else_body; _ } ->
      let acc = collect_assigned_locals_list acc then_body.desc in
      Option.fold ~none:acc
        ~some:(fun b -> collect_assigned_locals_list acc b.Annot.desc)
        else_body
  | Get _ | Path _ | Unreachable | Nop | Hole | Null | Char _ | String _ | Int _
  | Float _ | StructDefault _ ->
      acc

(* Accumulate into [acc] the block labels declared anywhere in [i], from the
   source AST (before any lowering, so synthesized labels from [while]/[dispatch]/
   [match] desugaring are never collected). Every case recurses; the labelled
   constructs also contribute their own label. The [dispatch]/[match] arm labels
   are branch targets, not declarations, so they are not collected. Mirrors the
   case coverage of {!collect_assigned_locals}. *)

and collect_assigned_locals_list acc l =
  List.fold_left collect_assigned_locals acc l

and collect_assigned_locals_opt acc o =
  match o with Some i -> collect_assigned_locals acc i | None -> acc

let rec collect_labels acc (i : _ Ast.instr) =
  let add acc label = match label with Some l -> l :: acc | None -> acc in
  match i.desc with
  | Block { label; block; _ }
  | Loop { label; block; _ }
  | TryTable { label; block; _ } ->
      collect_labels_list (add acc label) block.desc
  | While { label; cond; step; block; _ } ->
      let acc = collect_labels (add acc label) cond in
      let acc = Option.fold ~none:acc ~some:(collect_labels acc) step in
      collect_labels_list acc block.desc
  | If { label; cond; if_block; else_block; _ } ->
      let acc =
        collect_labels_list (collect_labels (add acc label) cond) if_block.desc
      in
      Option.fold ~none:acc
        ~some:(fun b -> collect_labels_list acc b.Annot.desc)
        else_block
  | Try { label; block; catches; catch_all; _ } ->
      let acc = collect_labels_list (add acc label) block.desc in
      let acc =
        List.fold_left
          (fun acc (_, b) -> collect_labels_list acc b.Annot.desc)
          acc catches
      in
      Option.fold ~none:acc
        ~some:(fun b -> collect_labels_list acc b.Annot.desc)
        catch_all
  | TryCatch { label; block; arms; _ } ->
      let acc = collect_labels_list (add acc label) block.desc in
      List.fold_left
        (fun acc a -> collect_labels_list acc a.arm_body.desc)
        acc arms
  | Call (t, args) | TailCall (t, args) ->
      collect_labels_list (collect_labels acc t) args
  | Set (_, _, e)
  | Tee (_, e)
  | Labelled (_, e)
  | Cast (e, _)
  | Test (e, _)
  | NonNull e
  | StructGet (e, _)
  | GetDescriptor e
  | StructDefaultDesc e
  | UnOp (_, e)
  | Br_if (_, e)
  | On (e, _)
  | Br_table (_, _, e)
  | Br_on_null (_, e)
  | Br_on_non_null (_, e)
  | Br_on_cast (_, _, e)
  | Br_on_cast_fail (_, _, e)
  | ThrowRef e
  | ArrayDefault (_, e)
  | ContNew (_, e) ->
      collect_labels acc e
  | Struct (_, fields) ->
      List.fold_left (fun acc (_, e) -> collect_labels_opt acc e) acc fields
  | StructDesc (d, fields) ->
      List.fold_left
        (fun acc (_, e) -> collect_labels_opt acc e)
        (collect_labels acc d) fields
  | CastDesc (e1, _, e2)
  | Br_on_cast_desc_eq (_, _, e1, e2)
  | Br_on_cast_desc_eq_fail (_, _, e1, e2)
  | StructSet (e1, _, e2)
  | Array (_, e1, e2)
  | ArraySegment (_, _, e1, e2)
  | ArrayGet (e1, e2)
  | BinOp (_, e1, e2) ->
      collect_labels (collect_labels acc e1) e2
  | ArraySet (e1, e2, e3) | Select (e1, e2, e3) ->
      collect_labels (collect_labels (collect_labels acc e1) e2) e3
  | ArrayFixed (_, l)
  | ContBind (_, _, l)
  | Suspend (_, l)
  | Resume (_, _, l)
  | ResumeThrow (_, _, _, l)
  | ResumeThrowRef (_, _, l)
  | Switch (_, _, l)
  | Throw (_, l)
  | Sequence l ->
      collect_labels_list acc l
  | Dispatch { index; arms; _ } ->
      List.fold_left
        (fun acc (_, b) -> collect_labels_list acc b.Annot.desc)
        (collect_labels acc index) arms
  | Match { scrutinee; arms; default } ->
      let acc = collect_labels acc scrutinee in
      let acc =
        List.fold_left
          (fun acc (_, b) -> collect_labels_list acc b.Annot.desc)
          acc arms
      in
      collect_labels_list acc default.desc
  | Let (_, body) -> collect_labels_opt acc body
  | Br (_, o) | Return o -> collect_labels_opt acc o
  | If_annotation { then_body; else_body; _ } ->
      let acc = collect_labels_list acc then_body.desc in
      Option.fold ~none:acc
        ~some:(fun b -> collect_labels_list acc b.Annot.desc)
        else_body
  | Get _ | Path _ | Unreachable | Nop | Hole | Null | Char _ | String _ | Int _
  | Float _ | StructDefault _ ->
      acc

(* The location of a trapping or effectful operation reached on the eagerly-
   evaluated spine of a [?:] branch [e], or [None] if the branch only reads
   locals/globals and computes pure arithmetic. Descends through pure operators
   (into the operands that are always evaluated) but stops at any nested control
   construct (an inner [if], [?:], block, loop, …): the sub-expressions guarded
   by it are not evaluated unconditionally, and a nested [?:] is linted in its
   own right. The hazard set matches the Wasm validator's ([lint_eager_select]
   in [Validation]): integer division/remainder, field and element accesses,
   [!], the descriptor cast, [array.new_data]/[array.new_elem], [unreachable],
   calls, assignments, throws, and stack-switching — but not plain casts (a
   [ref.cast] is diagnosed by [cast-always-fails] instead). *)

and collect_labels_list acc l = List.fold_left collect_labels acc l

and collect_labels_opt acc o =
  match o with Some i -> collect_labels acc i | None -> acc

let rec find_eager_hazard (e : _ Ast.instr) =
  let ( <|> ) o f = match o with Some _ -> o | None -> f () in
  let descend l =
    List.fold_left (fun acc e -> acc <|> fun () -> find_eager_hazard e) None l
  in
  match e.desc with
  (* Trapping or effectful operations: report the operation itself. *)
  | ArrayGet _ | ArraySet _ | StructGet _ | StructSet _ | GetDescriptor _
  | NonNull _ | CastDesc _ | ArraySegment _ | Unreachable | Call _ | TailCall _
  | Set _ | Tee _ | Throw _ | ThrowRef _ | ContNew _ | ContBind _ | Suspend _
  | Resume _ | ResumeThrow _ | ResumeThrowRef _ | Switch _ ->
      Some e.info
  | BinOp ({ desc = Div (Some _) | Rem _; _ }, _, _) -> Some e.info
  (* Pure operators: descend into their eagerly-evaluated operands. *)
  | BinOp (_, a, b) -> descend [ a; b ]
  | UnOp (_, a)
  | Cast (a, _)
  | Test (a, _)
  | Labelled (_, a)
  | ArrayDefault (_, a)
  | StructDefaultDesc a
  (* An [on]-clause only ever wraps a resume-family call — itself a hazard — so
     descend into it rather than treating it as a nested control construct. *)
  | On (a, _) ->
      find_eager_hazard a
  | Array (_, a, b) -> descend [ a; b ]
  | ArrayFixed (_, l) | Sequence l -> descend l
  | Struct (_, fields) -> descend (List.filter_map (fun (_, v) -> v) fields)
  | StructDesc (d, fields) ->
      find_eager_hazard d <|> fun () ->
      descend (List.filter_map (fun (_, v) -> v) fields)
  | Let (_, init) -> (
      match init with Some e -> find_eager_hazard e | None -> None)
  (* Constants, reads, and allocations of default values never trap; nested
     control constructs guard their sub-expressions, so stop there. *)
  | Get _ | Path _ | Int _ | Float _ | Char _ | String _ | Null | Nop | Hole
  | StructDefault _ | Block _ | Loop _ | While _ | If _ | TryTable _ | Try _
  | TryCatch _ | Br _ | Br_if _ | Br_table _ | Dispatch _ | Match _
  | Br_on_null _ | Br_on_non_null _ | Br_on_cast _ | Br_on_cast_fail _
  | Br_on_cast_desc_eq _ | Br_on_cast_desc_eq_fail _ | Return _ | Select _
  | If_annotation _ ->
      None

(*** Lint checks on constant operands ***)

(* Parse a Wax integer literal (decimal or [0x] hex, with [_] separators) to an
   [int64], or [None] if it is malformed or does not fit. *)
let int_literal_value s =
  Int64.of_string_opt (String.concat "" (String.split_on_char '_' s))

(* The [int64] value of a constant integer operand, folding a leading sign
   exactly as [To_wasm] does — so the lint fires only when the emitted operand is
   a folded [i32.const], matching what the Wasm validator sees. A negative literal
   is [UnOp (Neg, Int …)], not a bare [Int]; [To_wasm] folds a [Neg] only when its
   operand is a bare literal ([-40] -> [i32.const -40]), and treats [Pos] as
   transparent ([+-40] -> [i32.const -40]), but a [Neg] over anything else lowers
   to a runtime [i32.sub 0 x] ([--40] / [-+40]) that is NOT a constant operand. So
   fold a bare-literal [Neg] and recurse through [Pos] only; anything deeper is
   [None]. Folding a nested [Neg] here over-fires relative to the validator. *)
let rec int_operand_value (e : _ Ast.instr) =
  match e.desc with
  | Ast.Int s -> int_literal_value s
  | UnOp ({ desc = Neg; _ }, { desc = Ast.Int s; _ }) ->
      Option.map Int64.neg (int_literal_value s)
  | UnOp ({ desc = Pos; _ }, a) -> int_operand_value a
  | _ -> None

(* Whether [e] is a constant integer operand equal to zero. Signed, so a written
   [-0] / [+0] counts: the sign folds into the emitted [iNN.const 0] (see
   [int_operand_value]), which is what the Wasm validator's constant stack sees,
   so a bare-literal-only test would leave the wat form of [x /s -0] linted and
   the wax form silent. *)
let int_operand_value_is_zero e = int_operand_value e = Some 0L

(* [x << n] / [x >> n] with a constant [n] at least the operand's bit width:
   Wasm masks [n] modulo the width, so the shift is almost certainly not what
   was meant. The operand width comes from the result cell: a concrete i32/i64,
   or a still-flexible integer at its default width (Number/Int -> i32,
   LargeInt -> i64). This is deferred (see [ctx.deferred_lints]) until typing
   finishes, so a literal a later context pins to a wider type is already
   concrete here — [1 << 40] typed [i64] is fine, typed [i32] is not — and only a
   genuinely unconstrained operand falls back to a default. *)
let lint_shift ctx op result rhs =
  (* Parse a constant shift count unsigned: a hex literal past [2^63] wraps to a
     negative [int64] under a signed parse, so compare unsigned. Fold a leading
     sign exactly as [int_operand_value] / [To_wasm] do — a bare-literal [Neg]
     (a negative count, masked modulo the width, is [UnOp (Neg, Int …)]) and a
     transparent [Pos]; a [Neg] over anything else ([--n]) lowers to a runtime
     [i32.sub 0 x] the Wasm validator does not see as a constant, so do not fold
     it. A literal exceeding [u64] ([None]) is left alone (astronomically large,
     and beyond what the message can render). *)
  let of_int s =
    let bits = String.concat "" (String.split_on_char '_' s) in
    if String.starts_with ~prefix:"0x" bits then Int64.of_string_opt bits
    else Int64.of_string_opt ("0u" ^ bits)
  in
  let rec shift_count (e : _ Ast.instr) =
    match e.desc with
    | Ast.Int s -> of_int s
    | UnOp ({ desc = Neg; _ }, { desc = Ast.Int s; _ }) ->
        Option.map Int64.neg (of_int s)
    | UnOp ({ desc = Pos; _ }, a) -> shift_count a
    | _ -> None
  in
  match op.Annot.desc with
  | Shl | Shr _ -> (
      match
        match Cell.get result with
        | Valtype { internal = I32; _ } | Number | Int -> Some 32
        | Valtype { internal = I64; _ } | LargeInt -> Some 64
        | _ -> None
      with
      | None -> ()
      | Some width -> (
          match shift_count rhs with
          | Some n when Int64.unsigned_compare n (Int64.of_int width) >= 0 ->
              Error.shift_overflow ctx.diagnostics ~location:op.info ~width n
          | _ -> ()))
  | _ -> ()

(* Run and clear the lints deferred until their result cells were pinned (see
   [ctx.deferred_lints]). Called once each per-body scope (global initializers,
   then each function body) finishes typing, so the diagnostics stay in source
   order rather than all landing at the end of the module. *)
let flush_deferred_lints ctx =
  List.iter (fun f -> f ()) (List.rev !(ctx.deferred_lints));
  ctx.deferred_lints := []

(* Integer [/] or [%] by a constant zero always traps. [Div (Some _)] and
   [Rem _] are the integer forms ([Div None] is float division, which does not
   trap on a zero divisor). *)
let lint_division ctx (op : (Ast.binop, location) Ast.annotated) rhs =
  match op.desc with
  | (Div (Some _) | Rem _) when int_operand_value_is_zero rhs ->
      Error.division_by_zero ctx.diagnostics ~location:op.info
  | _ -> ()

(* Parse a Wax float literal (decimal or hex float with [_] separators, or the
   [nan:0x…] form) to an OCaml float, or [None] if it is malformed. *)
let float_literal_value s =
  if String.length s >= 3 && String.equal (String.sub s 0 3) "nan" then
    Some Float.nan
  else float_of_string_opt (String.concat "" (String.split_on_char '_' s))

(* Round an [f64] to the nearest representable [f32] (the demote the runtime
   applies), via the single-precision bit layout. *)
let round_to_f32 f = Int32.float_of_bits (Int32.bits_of_float f)

(* The float value of a constant operand, looking through a leading sign and a
   demote/promote to a float type. The latter matters because a constant [f32]
   has no literal suffix, so the decompiler prints it as [<lit> as f32] — a
   trapping conversion's constant operand ([(<big> as f32).trunc_i32_u()]) then
   hides behind that [as f32]. Round through the demote so the folded value is
   the one the conversion actually sees. *)
let rec float_operand_value i =
  match i.desc with
  | Ast.Float s -> float_literal_value s
  | UnOp ({ desc = Neg; _ }, { desc = Ast.Float s; _ }) ->
      (* [To_wasm] folds a [Neg] into a negated literal only when its operand is a
         bare literal ([-1e30] -> [f64.const -1e30]); a [Neg] over anything else
         ([--1e30]) lowers to a runtime [f64.neg] the Wasm validator does not fold,
         so — as for [int_operand_value] — fold only the bare-literal case. *)
      Option.map Float.neg (float_literal_value s)
  | UnOp ({ desc = Pos; _ }, e) -> float_operand_value e
  | Cast (e, Valtype F32) -> Option.map round_to_f32 (float_operand_value e)
  | Cast (e, Valtype F64) -> float_operand_value e
  | _ -> None

(* Whether a trapping (toward-zero) float-to-integer conversion of [f] to the
   given target/signage would trap: [f] is NaN or infinite, or its truncation
   lies outside the target range. Bounds are the exact powers of two, so a value
   is flagged only when it is definitely out of range (no false positives near a
   boundary the float type cannot represent exactly). *)
let float_conversion_traps target signage f =
  if not (Float.is_finite f) then true
  else
    let t = Float.trunc f in
    let pow2 n = Float.ldexp 1. n in
    match (target, signage) with
    | `I32, Signed -> t < -.pow2 31 || t >= pow2 31
    | `I32, Unsigned -> t < 0. || t >= pow2 32
    | `I64, Signed -> t < -.pow2 63 || t >= pow2 63
    | `I64, Unsigned -> t < 0. || t >= pow2 64

(* A trapping float-to-integer conversion ([f.trunc_i32_s()] and the like,
   which lower to [trunc], unlike the saturating [as i32_s]) of a constant float
   that is out of the target range: it always traps. *)
let lint_conversion ctx ~location ~target ~signage operand =
  match float_operand_value operand with
  | Some f when float_conversion_traps target signage f ->
      Error.conversion_out_of_range ctx.diagnostics ~location
  | _ -> ()

(* Whether two operands are the same pure read (a local or global [get]), so the
   two evaluations yield the same value with no side effect. Restricted to [get]
   to stay conservative — no calls, no field/array reads that could trap. *)
let identical_operands (l : _ Ast.instr) (r : _ Ast.instr) =
  match (l.desc, r.desc) with
  | Get a, Get b -> String.equal a.desc b.desc
  | _ -> false

(* A comparison whose result is constant regardless of its variable operand: an
   unsigned comparison against zero ([a <u 0] is false, [a >=u 0] is true), or a
   comparison of two identical operands ([a < a] is false, [a == a] is true).
   The signed/unsigned option marks an integer comparison; [Eq]/[Ne] carry no
   signage, so a self-comparison is only flagged for a concrete integer operand
   (a float [a == a] is false on NaN, and reference identity is a separate
   concern). *)
let lint_comparison ctx (op : (Ast.binop, location) Ast.annotated)
    (l : _ Ast.instr) (r : _ Ast.instr) =
  let is_int (e : _ Ast.instr) =
    match expression_type_opt e with
    | Some c -> (
        match Cell.get c with
        | Valtype { internal = I32 | I64; _ } -> true
        | _ -> false)
    | None -> false
  in
  let tautology =
    match op.desc with
    | Lt (Some Unsigned) when int_operand_value_is_zero r -> Some false
    | Ge (Some Unsigned) when int_operand_value_is_zero r -> Some true
    | Gt (Some Unsigned) when int_operand_value_is_zero l -> Some false
    | Le (Some Unsigned) when int_operand_value_is_zero l -> Some true
    | (Lt (Some _) | Gt (Some _)) when identical_operands l r -> Some false
    | (Le (Some _) | Ge (Some _)) when identical_operands l r -> Some true
    | Eq when identical_operands l r && is_int l -> Some true
    | Ne when identical_operands l r && is_int l -> Some false
    | _ -> None
  in
  match tautology with
  | Some value ->
      Error.tautological_comparison ctx.diagnostics ~location:op.info ~value
  | None -> ()

(* An arithmetic operation with no effect on its result (an identity operand or
   two identical operands), or whose result is a constant regardless of the
   variable operand (an absorbing operand). Off by default. *)
(* A concrete float operand, or a float literal not yet pinned to a width. The
   arithmetic identities below hold only for integers (see [lint_redundant]), and
   the Wasm validator likewise runs them only for integer binops, so both lints
   gate on this. *)
let is_float_operand e =
  match expression_type_opt e with
  | Some c -> (
      match Cell.get c with
      | Valtype { internal = F32 | F64; _ } | Float -> true
      | _ -> false)
  | None -> false

let lint_redundant ctx (op : (Ast.binop, location) Ast.annotated)
    (l : _ Ast.instr) (r : _ Ast.instr) =
  (* Look through a leading sign so a signed identity literal — [x + -0],
     [x * +1] — is recognised, as the Wasm validator does (it sees the folded
     [iNN.const]; [-0] is [UnOp (Neg, Int 0)], not a bare [Int], on this side). *)
  let is0 e = int_operand_value e = Some 0L in
  let is1 e = int_operand_value e = Some 1L in
  let is_int e =
    match expression_type_opt e with
    | Some c -> (
        match Cell.get c with
        | Valtype { internal = I32 | I64; _ } -> true
        | _ -> false)
    | None -> false
  in
  (* These identities and absorptions hold only for integer arithmetic — a float
     [0.0 * x] is NaN when [x] is NaN or an infinity, and [-0.0 + 0.0] is [+0.0],
     so neither result is constant or effect-free (see [is_float_operand]). *)
  let is_float = is_float_operand in
  let no_effect () =
    Error.redundant_operation ctx.diagnostics ~location:op.info
      (Wax_utils.Message.text "This operation has no effect on its result.")
  in
  let always v =
    Error.redundant_operation ctx.diagnostics ~location:op.info
      Wax_utils.Message.(
        (text "This operation always yields" ++ int64 v) ^^ text ".")
  in
  if is_float l || is_float r then ()
  else
    match op.desc with
    | Add when is0 l || is0 r -> no_effect () (* x + 0 *)
    | (Sub | Shl | Shr _) when is0 r -> no_effect () (* x - 0, x << 0 *)
    | Mul when is1 l || is1 r -> no_effect () (* x * 1 *)
    | Div (Some _) when is1 r -> no_effect () (* x / 1 *)
    | (Or | Xor) when is0 l || is0 r -> no_effect () (* x | 0, x ^ 0 *)
    | (And | Or) when identical_operands l r -> no_effect () (* x & x, x | x *)
    | Mul when is0 l || is0 r -> always 0L (* x * 0 *)
    | And when is0 l || is0 r -> always 0L (* x & 0 *)
    | Rem _ when is1 r -> always 0L (* x % 1 *)
    | Xor when identical_operands l r -> always 0L (* x ^ x (integer bitwise) *)
    (* [x - x] is 0 only for integers: a float [x - x] is NaN when [x] is NaN or
     an infinity, so the result is not a constant. *)
    | Sub when identical_operands l r && is_int l -> always 0L
    | _ -> ()

(* [-e] has no Wasm instruction of its own: it lowers to [0 - e], so the Wasm
   validator sees the [x - 0] identity whenever [e] is zero and reports it there.
   Mirror it here, with the same wording — it is the same finding, reached through
   the lowering — for the one shape that reaches it: a bare literal folds ([-0]
   becomes the constant [i32.const -0] and emits no subtraction at all, so the
   validator stays silent and so must this), while a negation of anything else
   zero-valued ([-(-0)]) does emit the subtraction. Integers only, as for the
   binop identities: a float [-0.0] genuinely produces negative zero. *)
let lint_redundant_unop ctx (op : (Ast.unop, location) Ast.annotated)
    (e : _ Ast.instr) =
  match op.desc with
  | Ast.Neg
    when (not (is_float_operand e))
         && int_operand_value e = Some 0L
         && match e.Ast.desc with Ast.Int _ -> false | _ -> true ->
      Error.redundant_operation ctx.diagnostics ~location:op.info
        (Wax_utils.Message.text "This operation has no effect on its result.")
  (* [~e] lowers to [e ^ -1], so the validator sees the [0 ^ x] identity when
     [e] is a constant zero. Nothing folds here, so a bare [~0] counts too. *)
  | Ast.BitNot when int_operand_value e = Some 0L ->
      Error.redundant_operation ctx.diagnostics ~location:op.info
        (Wax_utils.Message.text "This operation has no effect on its result.")
  | Neg | Pos | Not | BitNot -> ()

(* A branch, loop, or [select] condition that is a constant literal, so it
   always takes the same path. [is_while] excludes the idiomatic infinite loop
   [while <nonzero>] (only [while 0], a loop that never runs, is flagged). *)
let lint_condition ctx ?(is_while = false) (cond : _ Ast.instr) =
  (match int_operand_value cond with
  | Some n ->
      let value = n <> 0L in
      if not (is_while && value) then
        Error.constant_condition ctx.diagnostics ~location:cond.info ~value
  | None -> ());
  (* [a & b] as a condition, with a test on one side and, on the other, a
     value that is neither a test nor a constant: a constant is a mask
     ([flags & 4]), which tests that bit as intended. Two plain values
     ([flags & mask]) cannot be told from a mask test, so are left alone. *)
  let rec is_test (e : _ Ast.instr) =
    match e.desc with
    | BinOp ({ desc = Eq | Ne | Lt _ | Gt _ | Le _ | Ge _; _ }, _, _)
    | UnOp ({ desc = Not; _ }, _)
    | Test _ ->
        true
    | BinOp ({ desc = And | Or; _ }, a, b) -> is_test a && is_test b
    | _ -> false
  in
  match cond.desc with
  | BinOp ({ desc = And; info }, a, b) ->
      let plain (e : _ Ast.instr) =
        (not (is_test e)) && Option.is_none (int_operand_value e)
      in
      (* The operand as written, for the hint, when it is short. *)
      let text (e : _ Ast.instr) =
        match source_slice ctx e.info with
        | Some s when String.length s <= 30 && not (String.contains s '\n') ->
            Some s
        | _ -> None
      in
      if is_test a && plain b then
        Error.bitwise_condition ctx.diagnostics ~location:info ~value:b.info
          ~value_text:(text b)
      else if is_test b && plain a then
        Error.bitwise_condition ctx.diagnostics ~location:info ~value:a.info
          ~value_text:(text a)
  | _ -> ()

(* With no [else] and no branch hint, [if a && b { e }] compiles to
   [if a { if b { e } }] (see [To_wasm]), and so does the [if] a [while] lowers
   to: the right operand of each [&&] is then an [if] condition too, as the
   Wasm validator sees it. The left one is the condition of the [&&] itself,
   linted as such. *)
let rec lint_and_operands ctx (cond : _ Ast.instr) =
  let shape (c : _ Ast.instr) =
    match c.desc with
    | If { logical = Some Logical_and; _ } ->
        Ast_utils.logical_shape Logical_and c
    | _ -> None
  in
  match shape cond with
  | Some (a, b) ->
      lint_and_operands ctx a;
      if Option.is_some (shape b) then lint_and_operands ctx b
      else lint_condition ctx b
  | None -> ()

(* [nullable-access]: in a typed function body, every field or array access
   through a nullable reference, which traps if the reference is null. The
   accesses are those that compile to [struct.get]/[set], [array.get]/[set],
   [array.len] and the [fill]/[copy]/[init] array instructions, so the report
   matches the Wasm validator's [lint_nullable_access], one per instruction. *)
let lint_nullable_access ctx body =
  (* Whether [e] is a nullable reference to a struct ([`Struct]), to an array
     type ([`Array]), or to any array ([`Any_array], as [array.len] takes). The
     null type [&?none] counts as a struct or an array type, so a [length()]
     call on it is reported once, at the inner access. *)
  let nullable kind (e : _ Ast.instr) =
    match Option.map Cell.get (expression_type_opt e) with
    | Some (Valtype { typ; _ }) -> (
        match unalias ctx.type_context typ with
        | Ref { nullable = true; typ = None_ } -> kind <> `Any_array
        | Ref { nullable = true; typ = Array } -> kind = `Any_array
        | Ref { nullable = true; typ = Type t | Exact t } -> (
            (* A plain lookup: this is no reference to the type. *)
            match Hashtbl.find_opt ctx.type_context.types.tbl t.desc with
            | Some (_, def) -> (
                match (def.typ, kind) with
                | Struct _, `Struct | Array _, (`Array | `Any_array) -> true
                | _ -> false)
            | None -> false)
        | _ -> false)
    | _ -> false
  in
  let report (i : _ Ast.instr) =
    Error.nullable_access ctx.diagnostics ~location:(snd i.info)
  in
  List.iter
    (Ast_utils.iter_instr (fun (i : _ Ast.instr) ->
         match i.desc with
         | Call ({ desc = StructGet (r, m); _ }, args)
           when List.mem m.desc [ "length"; "fill"; "copy"; "init" ]
                && (nullable `Any_array r
                   || m.desc = "copy"
                      &&
                      match args with
                      | [ _; src; _; _ ] -> nullable `Array src
                      | _ -> false) ->
             report i
         | (StructGet (r, _) | StructSet (r, _, _)) when nullable `Struct r ->
             report i
         | (ArrayGet (r, _) | ArraySet (r, _, _)) when nullable `Array r ->
             report i
         | _ -> ()))
    body

(* Report an eager-evaluation hazard in the [?:] branch [arm]; [select] is the
   location of the whole [?:] (for the secondary caret). *)
let lint_eager_select ctx ~select arm =
  match find_eager_hazard arm with
  | Some location -> Error.eager_select ctx.diagnostics ~location ~select
  | None -> ()

let is_mutable_global ctx name =
  (not (StringMap.mem name ctx.locals))
  &&
  match Hashtbl.find_opt ctx.globals.tbl name with
  | Some (mut, _) -> mut
  | None -> (
      match Hashtbl.find_opt ctx.import_globals.tbl name with
      | Some (mut, _) -> mut
      | None -> false)

(* Names assigned ([Set]/[Tee]) in [e] that are not shadowed by a [Let] or
   [match] binding inside [e]. *)
let collect_outer_writes (e : location Ast.instr) =
  let rec instr shadowed acc (x : location Ast.instr) =
    match x.desc with
    | Set (id, _, e) | Tee (id, e) ->
        let acc =
          if StringSet.mem id.desc shadowed then acc
          else StringSet.add id.desc acc
        in
        instr shadowed acc e
    | Block { block; _ } | Loop { block; _ } | TryTable { block; _ } ->
        seq shadowed acc block.desc
    | While { cond; step; block; _ } ->
        let acc = instr shadowed acc cond in
        let acc = Option.fold ~none:acc ~some:(instr shadowed acc) step in
        seq shadowed acc block.desc
    | If { cond; if_block; else_block; _ } ->
        let acc = seq shadowed (instr shadowed acc cond) if_block.desc in
        Option.fold ~none:acc
          ~some:(fun b -> seq shadowed acc b.Annot.desc)
          else_block
    | Try { block; catches; catch_all; _ } ->
        let acc = seq shadowed acc block.desc in
        let acc =
          List.fold_left
            (fun acc (_, b) -> seq shadowed acc b.Annot.desc)
            acc catches
        in
        Option.fold ~none:acc
          ~some:(fun b -> seq shadowed acc b.Annot.desc)
          catch_all
    | TryCatch { block; arms; _ } ->
        let acc = seq shadowed acc block.desc in
        List.fold_left (fun acc a -> seq shadowed acc a.arm_body.desc) acc arms
    | Dispatch { index; arms; _ } ->
        let acc = instr shadowed acc index in
        List.fold_left
          (fun acc (_, b) -> seq shadowed acc b.Annot.desc)
          acc arms
    | Match { scrutinee; arms; default } ->
        let acc = instr shadowed acc scrutinee in
        let acc =
          List.fold_left
            (fun acc (arm, b) ->
              let shadowed' =
                match arm with
                | MatchCast (Some id, _) -> StringSet.add id.desc shadowed
                | MatchCast (None, _) | MatchNull -> shadowed
              in
              seq shadowed' acc b.Annot.desc)
            acc arms
        in
        seq shadowed acc default.desc
    | If_annotation { then_body; else_body; _ } ->
        let acc = seq shadowed acc then_body.desc in
        Option.fold ~none:acc
          ~some:(fun b -> seq shadowed acc b.Annot.desc)
          else_body
    | Sequence l
    | ArrayFixed (_, l)
    | ContBind (_, _, l)
    | Suspend (_, l)
    | Resume (_, _, l)
    | ResumeThrow (_, _, _, l)
    | ResumeThrowRef (_, _, l)
    | Switch (_, _, l)
    | Throw (_, l) ->
        list shadowed acc l
    | Call (a, l) | TailCall (a, l) -> list shadowed (instr shadowed acc a) l
    | Select (a, b, c) | ArraySet (a, b, c) ->
        instr shadowed (instr shadowed (instr shadowed acc a) b) c
    | BinOp (_, a, b)
    | StructSet (a, _, b)
    | Array (_, a, b)
    | ArraySegment (_, _, a, b)
    | ArrayGet (a, b)
    | CastDesc (a, _, b)
    | Br_on_cast_desc_eq (_, _, a, b)
    | Br_on_cast_desc_eq_fail (_, _, a, b) ->
        instr shadowed (instr shadowed acc a) b
    | Struct (_, fields) ->
        List.fold_left
          (fun acc (_, v) -> Option.fold ~none:acc ~some:(instr shadowed acc) v)
          acc fields
    | StructDesc (d, fields) ->
        List.fold_left
          (fun acc (_, v) -> Option.fold ~none:acc ~some:(instr shadowed acc) v)
          (instr shadowed acc d) fields
    | UnOp (_, a)
    | Labelled (_, a)
    | Cast (a, _)
    | Test (a, _)
    | NonNull a
    | StructGet (a, _)
    | GetDescriptor a
    | StructDefaultDesc a
    | ArrayDefault (_, a)
    | On (a, _)
    | Br_if (_, a)
    | Br_table (_, _, a)
    | Br_on_null (_, a)
    | Br_on_non_null (_, a)
    | Br_on_cast (_, _, a)
    | Br_on_cast_fail (_, _, a)
    | ThrowRef a
    | ContNew (_, a) ->
        instr shadowed acc a
    | Let (_, init) | Br (_, init) | Return init ->
        Option.fold ~none:acc ~some:(instr shadowed acc) init
    | Get _ | Path _ | Int _ | Float _ | Char _ | String _ | Null | Unreachable
    | Nop | Hole | StructDefault _ ->
        acc
  and list shadowed acc l = List.fold_left (instr shadowed) acc l
  and seq shadowed acc = function
    | [] -> acc
    | ({ desc = Let (bindings, init); _ } : location Ast.instr) :: rest ->
        let acc = Option.fold ~none:acc ~some:(instr shadowed acc) init in
        let shadowed' =
          List.fold_left
            (fun s (id, _) ->
              Option.fold ~none:s
                ~some:(fun (id : Ast.ident) -> StringSet.add id.desc s)
                id)
            shadowed bindings
        in
        seq shadowed' acc rest
    | x :: rest -> seq shadowed (instr shadowed acc x) rest
  in
  instr StringSet.empty StringSet.empty e

(* First read in [e] of a variable in [assigned] or, when [calls] is true, of a
   mutable global. Respects inner [Let] and [match] shadowing. *)
let find_select_read ctx ~assigned ~calls (e : location Ast.instr) =
  let ( <|> ) o f = match o with Some _ -> o | None -> f () in
  let conflicts shadowed name =
    (not (StringSet.mem name shadowed))
    && (StringSet.mem name assigned || (calls && is_mutable_global ctx name))
  in
  let rec instr shadowed (x : location Ast.instr) =
    match x.desc with
    | Get id -> if conflicts shadowed id.desc then Some id.info else None
    | Struct (_, fields) ->
        List.fold_left
          (fun acc ((name : Ast.ident), v) ->
            acc <|> fun () ->
            match v with
            | Some e -> instr shadowed e
            | None ->
                if conflicts shadowed name.desc then Some name.info else None)
          None fields
    | StructDesc (d, fields) ->
        instr shadowed d <|> fun () ->
        List.fold_left
          (fun acc ((name : Ast.ident), v) ->
            acc <|> fun () ->
            match v with
            | Some e -> instr shadowed e
            | None ->
                if conflicts shadowed name.desc then Some name.info else None)
          None fields
    | Block { block; _ } | Loop { block; _ } | TryTable { block; _ } ->
        seq shadowed block.desc
    | While { cond; step; block; _ } ->
        instr shadowed cond <|> fun () ->
        Option.bind step (instr shadowed) <|> fun () -> seq shadowed block.desc
    | If { cond; if_block; else_block; _ } ->
        instr shadowed cond <|> fun () ->
        seq shadowed if_block.desc <|> fun () ->
        Option.bind else_block (fun b -> seq shadowed b.Annot.desc)
    | Try { block; catches; catch_all; _ } ->
        seq shadowed block.desc <|> fun () ->
        List.fold_left
          (fun acc (_, b) -> acc <|> fun () -> seq shadowed b.Annot.desc)
          None catches
        <|> fun () -> Option.bind catch_all (fun b -> seq shadowed b.Annot.desc)
    | TryCatch { block; arms; _ } ->
        seq shadowed block.desc <|> fun () ->
        List.fold_left
          (fun acc a -> acc <|> fun () -> seq shadowed a.arm_body.desc)
          None arms
    | Dispatch { index; arms; _ } ->
        instr shadowed index <|> fun () ->
        List.fold_left
          (fun acc (_, b) -> acc <|> fun () -> seq shadowed b.Annot.desc)
          None arms
    | Match { scrutinee; arms; default } ->
        instr shadowed scrutinee <|> fun () ->
        List.fold_left
          (fun acc (arm, b) ->
            acc <|> fun () ->
            let shadowed' =
              match arm with
              | MatchCast (Some id, _) -> StringSet.add id.desc shadowed
              | MatchCast (None, _) | MatchNull -> shadowed
            in
            seq shadowed' b.Annot.desc)
          None arms
        <|> fun () -> seq shadowed default.desc
    | If_annotation { then_body; else_body; _ } ->
        seq shadowed then_body.desc <|> fun () ->
        Option.bind else_body (fun b -> seq shadowed b.Annot.desc)
    | Sequence l
    | ArrayFixed (_, l)
    | ContBind (_, _, l)
    | Suspend (_, l)
    | Resume (_, _, l)
    | ResumeThrow (_, _, _, l)
    | ResumeThrowRef (_, _, l)
    | Switch (_, _, l)
    | Throw (_, l) ->
        list shadowed l
    | Call (a, l) | TailCall (a, l) ->
        instr shadowed a <|> fun () -> list shadowed l
    | Select (a, b, c) | ArraySet (a, b, c) ->
        instr shadowed a <|> fun () ->
        instr shadowed b <|> fun () -> instr shadowed c
    | BinOp (_, a, b)
    | StructSet (a, _, b)
    | Array (_, a, b)
    | ArraySegment (_, _, a, b)
    | ArrayGet (a, b)
    | CastDesc (a, _, b)
    | Br_on_cast_desc_eq (_, _, a, b)
    | Br_on_cast_desc_eq_fail (_, _, a, b) ->
        instr shadowed a <|> fun () -> instr shadowed b
    | UnOp (_, a)
    | Set (_, _, a)
    | Tee (_, a)
    | Labelled (_, a)
    | Cast (a, _)
    | Test (a, _)
    | NonNull a
    | StructGet (a, _)
    | GetDescriptor a
    | StructDefaultDesc a
    | ArrayDefault (_, a)
    | On (a, _)
    | Br_if (_, a)
    | Br_table (_, _, a)
    | Br_on_null (_, a)
    | Br_on_non_null (_, a)
    | Br_on_cast (_, _, a)
    | Br_on_cast_fail (_, _, a)
    | ThrowRef a
    | ContNew (_, a) ->
        instr shadowed a
    | Let (_, init) | Br (_, init) | Return init ->
        Option.bind init (instr shadowed)
    | Path _ | Int _ | Float _ | Char _ | String _ | Null | Unreachable | Nop
    | Hole | StructDefault _ ->
        None
  and list shadowed l =
    List.fold_left (fun acc x -> acc <|> fun () -> instr shadowed x) None l
  and seq shadowed = function
    | [] -> None
    | ({ desc = Let (bindings, init); _ } : location Ast.instr) :: rest ->
        Option.bind init (instr shadowed) <|> fun () ->
        let shadowed' =
          List.fold_left
            (fun s (id, _) ->
              Option.fold ~none:s
                ~some:(fun (id : Ast.ident) -> StringSet.add id.desc s)
                id)
            shadowed bindings
        in
        seq shadowed' rest
    | x :: rest -> instr shadowed x <|> fun () -> seq shadowed rest
  in
  instr StringSet.empty e

(* Report a [?:] condition whose side effects interact with a branch: [select]
   evaluates both branches before the condition, so a branch that reads a local
   assigned in [cond] — or a mutable global while [cond] may call — sees the
   value before [cond] runs. Branches that already carry an eager hazard are
   skipped so [?:] is not warned twice on the same branch. *)
let lint_select_order ctx cond t e =
  if ctx.warn_unused then
    let assigned = collect_outer_writes cond in
    let calls = may_call cond in
    if (not (StringSet.is_empty assigned)) || calls then
      let check_arm arm =
        match find_eager_hazard arm with
        | Some _ -> None
        | None -> find_select_read ctx ~assigned ~calls arm
      in
      let read =
        match check_arm t with Some _ as r -> r | None -> check_arm e
      in
      match read with
      | Some read ->
          Error.select_condition_order ctx.diagnostics ~location:cond.info ~read
      | None -> ()

(* Human-readable name of a binary operator's precedence class, for the
   [precedence] lint's message. The classification and the confusing-mix table
   are shared with the Wax printer — see {!Ast_utils.binop_kind} and
   {!Ast_utils.confusing_precedence}. *)
let binop_kind_name = function
  | `Shift -> "shift"
  | `Arith -> "arithmetic"
  | `Bitwise -> "bitwise"
  | `Comparison -> "comparison"

(* Whether the operand [child] of a binary operator was written parenthesized.
   Parentheses are erased by the grammar ([1 << (n - 1)] and [1 << n - 1] parse
   to the same tree), so this is decided from the source text: a parenthesized
   operand is immediately preceded by [(] (a right operand) or followed by [)]
   (a left operand), skipping whitespace. With no source available, assume it is
   parenthesized (so the lint stays silent rather than risk a false positive). *)
let operand_parenthesized ctx ~(op : (Ast.binop, location) Ast.annotated) ~side
    (child : _ Ast.instr) =
  match Wax_utils.Diagnostic.source ctx.diagnostics with
  | None -> true
  | Some src ->
      let is_space = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false in
      let n = String.length src in
      (* Index of the next significant (non-trivia) character at or after [i],
         skipping whitespace and comments — line ([//…]) and nesting block
         ([/*…*/]) — so a comment between an operand and its bracket does not
         hide the parenthesis (a whitespace-only skip used to warn spuriously). *)
      let rec skip_fwd i =
        if i >= n then i
        else if is_space src.[i] then skip_fwd (i + 1)
        else if i + 1 < n && src.[i] = '/' && src.[i + 1] = '/' then
          let rec eol j = if j >= n || src.[j] = '\n' then j else eol (j + 1) in
          skip_fwd (eol (i + 2))
        else if i + 1 < n && src.[i] = '/' && src.[i + 1] = '*' then
          let rec blk depth j =
            if j + 1 >= n then n
            else if src.[j] = '/' && src.[j + 1] = '*' then
              blk (depth + 1) (j + 2)
            else if src.[j] = '*' && src.[j + 1] = '/' then
              if depth = 1 then j + 2 else blk (depth - 1) (j + 2)
            else blk depth (j + 1)
          in
          skip_fwd (blk 1 (i + 2))
        else i
      in
      let significant_is c from = from < n && src.[from] = c in
      (* Both operands are tested by scanning forward, since a parenthesised
         operand always has a bracket downstream: the right operand's [(] follows
         the operator, the left operand's [)] follows the operand. *)
      let from =
        match side with
        | `Right -> skip_fwd op.info.loc_end.pos_cnum
        | `Left -> skip_fwd child.info.loc_end.pos_cnum
      in
      significant_is (match side with `Right -> '(' | `Left -> ')') from

(* The [precedence] lint: flag a binary operator [op] one of whose operands is
   itself a binary operator of a confusingly-related class (see
   {!Ast_utils.confusing_precedence}), written without disambiguating
   parentheses. The Wax printer parenthesises exactly these mixes (see
   [Output]), so re-printed / decompiled Wax stays quiet under the lint. *)
let lint_precedence ctx (op : (binop, location) annotated) e1 e2 =
  let outer = Ast_utils.binop_kind op.desc in
  List.iter
    (fun (child, side) ->
      match child.desc with
      | BinOp (inner_op, _, _)
        when Ast_utils.confusing_precedence outer
               (Ast_utils.binop_kind inner_op.desc)
             && not (operand_parenthesized ctx ~op ~side child) ->
          (* The fix is to parenthesise the tighter-binding sub-expression the
             lint identifies ([child]). An edit is one contiguous replacement, so
             it replaces [child]'s span with '(' ^ its source slice ^ ')'. *)
          let edit =
            match Wax_utils.Diagnostic.source ctx.diagnostics with
            | Some src ->
                let s = child.info.loc_start.pos_cnum
                and e = child.info.loc_end.pos_cnum in
                if 0 <= s && s <= e && e <= String.length src then
                  Some
                    {
                      Wax_utils.Diagnostic.edit_location = child.info;
                      new_text = "(" ^ String.sub src s (e - s) ^ ")";
                    }
                else None
            | None -> None
          in
          Error.precedence ?edit ctx.diagnostics ~location:op.info
            ~inner:inner_op.info ~outer_kind:(binop_kind_name outer)
            ~inner_kind:(binop_kind_name (Ast_utils.binop_kind inner_op.desc))
      | _ -> ())
    [ (e1, `Left); (e2, `Right) ]

(* Walk the source AST (before any lowering, so [while] keeps its own condition
   rather than the [if] it desugars to) and report the purely-syntactic lints: a
   constant branch/loop/select condition, and a drop ([_ = e]) of a
   side-effect-free expression. Runs once over the source rather than in the type
   checker's expression handling. Mirrors the case coverage of
   {!collect_labels}. *)
(* The closing brace of an arm's body, where the fall-through warning points. *)
let closing_brace (body : (_, location) Ast.annotated) =
  let e = body.info.loc_end in
  { loc_start = { e with pos_cnum = e.pos_cnum - 1 }; loc_end = e }

(* A non-empty arm that certainly finishes runs on into the next arm. An empty
   arm is how two cases share one body, so it is left alone. *)
let arm_falls_through (body : (_ Ast.instr list, location) Ast.annotated) =
  body.desc <> [] && sequence_completion body.desc = Completes

(* Each [match] arm but the default runs on into the next arm, or into the
   default after the last one. *)
let lint_match_arms ctx arms default =
  let rec go = function
    | body :: (next :: _ as rest) ->
        if arm_falls_through body then
          Error.arm_fallthrough ctx.diagnostics ~location:(closing_brace body)
            ~next:next.Annot.info ~construct:`Match;
        go rest
    | [ body ] ->
        if arm_falls_through body then
          Error.arm_fallthrough ctx.diagnostics ~location:(closing_brace body)
            ~next:default.Annot.info ~construct:`Match
    | [] -> ()
  in
  go arms

(* A [try] arm that finishes falls into the next arm, which is the intended
   "normalize, then handle" idiom when it passes on that arm's payload. Only
   a fall-through into an arm that takes nothing (a tag with no payload, or a
   catch-all, without [&]) is reported. The tag is read from the table
   directly, so that this check does not mark it used. *)
let lint_try_arms ctx (arms : _ Ast.trycatch_arm list) =
  let takes_nothing (a : _ Ast.trycatch_arm) =
    (not a.arm_ref)
    &&
    match a.arm_tag with
    | None -> true
    | Some tag -> (
        match Hashtbl.find_opt ctx.tags.tbl tag.desc with
        | Some (ft : functype) -> ft.params = [||]
        | None -> false)
  in
  let rec go = function
    | (a : _ Ast.trycatch_arm) :: (next :: _ as rest) ->
        if arm_falls_through a.arm_body && takes_nothing next then
          Error.arm_fallthrough ctx.diagnostics
            ~location:(closing_brace a.arm_body) ~next:next.arm_body.info
            ~construct:`Try;
        go rest
    | [ _ ] | [] -> ()
  in
  go arms

let rec lint_source ctx (i : _ Ast.instr) =
  let list l = List.iter (lint_source ctx) l in
  let opt o = Option.iter (lint_source ctx) o in
  match i.desc with
  | If { typ; cond; if_block; else_block; _ } ->
      lint_condition ctx cond;
      if
        else_block = None && typ.params = [||] && typ.results = [||]
        && Wax_wasm.Hints.is_empty i.hints
      then lint_and_operands ctx cond;
      lint_source ctx cond;
      list if_block.desc;
      Option.iter (fun b -> list b.Annot.desc) else_block
  | While { cond; step; block; _ } ->
      lint_condition ctx ~is_while:true cond;
      lint_and_operands ctx cond;
      lint_source ctx cond;
      opt step;
      list block.desc
  | Select (c, t, e) ->
      lint_condition ctx c;
      lint_eager_select ctx ~select:i.info t;
      lint_eager_select ctx ~select:i.info e;
      lint_source ctx c;
      lint_source ctx t;
      lint_source ctx e
  | Br_if (_, c) ->
      (* A br_if that carries a value has operand [Sequence [values…; cond]], so
         the condition is the last element; a bare br_if's operand is the
         condition itself. *)
      let cond =
        match c.desc with
        | Sequence (_ :: _ as seq) -> List.nth seq (List.length seq - 1)
        | _ -> c
      in
      lint_condition ctx cond;
      lint_source ctx c
  | Loop { label; block; _ } ->
      (* An unlabelled loop can never be a branch target; a labelled one is
         checked once the body is typed, with the unused labels. *)
      (match label with
      | None ->
          let start = i.info.loc_start in
          Error.loop_runs_once ctx.diagnostics ~labelled:false
            ~location:
              {
                loc_start = start;
                loc_end = { start with pos_cnum = start.pos_cnum + 4 };
              }
      | Some l ->
          ctx.loop_labels :=
            IntSet.add l.info.loc_start.pos_cnum !(ctx.loop_labels));
      list block.desc
  | Block { block; _ } | TryTable { block; _ } -> list block.desc
  | Try { block; catches; catch_all; _ } ->
      list block.desc;
      List.iter (fun (_, b) -> list b.Annot.desc) catches;
      Option.iter (fun b -> list b.Annot.desc) catch_all
  | TryCatch { block; arms; _ } ->
      list block.desc;
      lint_try_arms ctx arms;
      List.iter (fun a -> list a.arm_body.desc) arms
  | Call (t, args) | TailCall (t, args) ->
      lint_source ctx t;
      list args
  | Set (id, op, e) ->
      (* A plain self-assignment [x = x] has no effect. A compound assignment
         [x op= x] is not redundant (e.g. [x += x] doubles it). The pointless-
         drop check lives in the [Let] case, since a drop [_ = e] is an anonymous
         binding. *)
      (match (op, e.desc) with
      | None, Get id' when String.equal id.desc id'.desc ->
          Error.redundant_operation ctx.diagnostics ~location:i.info
            (Wax_utils.Message.text
               "This assignment writes the variable back to itself.")
      | _ -> ());
      lint_source ctx e
  | Tee (_, e)
  | Labelled (_, e)
  | Cast (e, _)
  | Test (e, _)
  | NonNull e
  | StructGet (e, _)
  | GetDescriptor e
  | StructDefaultDesc e
  | UnOp (_, e)
  | On (e, _)
  | Br_table (_, _, e)
  | Br_on_null (_, e)
  | Br_on_non_null (_, e)
  | Br_on_cast (_, _, e)
  | Br_on_cast_fail (_, _, e)
  | ThrowRef e
  | ArrayDefault (_, e)
  | ContNew (_, e) ->
      lint_source ctx e
  | Struct (_, fields) ->
      List.iter (fun (_, e) -> Option.iter (lint_source ctx) e) fields
  | StructDesc (d, fields) ->
      lint_late_operand ~kind:`Struct_desc ctx ~late:d
        (List.filter_map snd fields);
      lint_source ctx d;
      List.iter (fun (_, e) -> Option.iter (lint_source ctx) e) fields
  | BinOp (op, e1, e2) ->
      lint_precedence ctx op e1 e2;
      lint_source ctx e1;
      lint_source ctx e2
  | Br_on_cast_desc_eq (_, _, e1, e2) | Br_on_cast_desc_eq_fail (_, _, e1, e2)
    ->
      lint_late_operand ~kind:`Branch_desc ctx ~late:e2 [ e1 ];
      lint_source ctx e1;
      lint_source ctx e2
  | CastDesc (e1, _, e2)
  | StructSet (e1, _, e2)
  | Array (_, e1, e2)
  | ArraySegment (_, _, e1, e2)
  | ArrayGet (e1, e2) ->
      lint_source ctx e1;
      lint_source ctx e2
  | ArraySet (e1, e2, e3) ->
      lint_source ctx e1;
      lint_source ctx e2;
      lint_source ctx e3
  | ArrayFixed (_, l)
  | ContBind (_, _, l)
  | Suspend (_, l)
  | Resume (_, _, l)
  | ResumeThrow (_, _, _, l)
  | ResumeThrowRef (_, _, l)
  | Switch (_, _, l)
  | Throw (_, l)
  | Sequence l ->
      list l
  | Dispatch { index; arms; _ } ->
      lint_source ctx index;
      List.iter (fun (_, b) -> list b.Annot.desc) arms
  | Match { scrutinee; arms; default } ->
      lint_source ctx scrutinee;
      lint_match_arms ctx (List.map snd arms) default;
      List.iter (fun (_, b) -> list b.Annot.desc) arms;
      list default.desc
  | Let (bindings, body) ->
      (* A drop [_ = e] is a single anonymous binding; if [e] is effect-free,
         computing it only to discard the result is pointless. *)
      (match (bindings, body) with
      | [ (None, _) ], Some e when is_effectless ctx e ->
          Error.unused_result ctx.diagnostics ~location:e.info
      | _ -> ());
      opt body
  | Br (_, o) | Return o -> opt o
  | If_annotation { then_body; else_body; _ } ->
      list then_body.desc;
      Option.iter (fun b -> list b.Annot.desc) else_body
  | Get _ | Path _ | Unreachable | Nop | Hole | Null | Char _ | String _ | Int _
  | Float _ | StructDefault _ ->
      ()
