open Wax_lang
open Ast

let mark_fallthrough (body : location instr list) =
  if Ast_utils.reaches_end body then body @ [ no_loc_instr Fallthrough ]
  else body

(* The statements that leave the values a branch carries: none for a hole,
   which stands for a value already on the stack. *)
let rec carried (v : location instr) =
  match v.desc with
  | Hole -> []
  | Sequence l -> List.concat_map carried l
  | _ -> [ v ]

let strip_exit ?(can_strip = fun _ -> true) ~join (body : location instr list) =
  match List.rev body with
  | { desc = Br (l, v); hints; _ } :: rev_rest
    when l.desc = join && Wax_wasm.Hints.is_empty hints && can_strip l ->
      let stripped =
        List.rev_append rev_rest
          (match v with Some v -> carried v | None -> [])
      in
      if
        Ast_utils.reaches_end stripped
        && not (Ast_utils.ends_in_fallthrough stripped)
      then Some stripped
      else None
  | _ -> None

let targets name instrs =
  let found = ref false in
  List.iter
    (Ast_utils.iter_instr (fun i ->
         if
           List.exists
             (fun (l : label) -> l.desc = name)
             (Recover_trycatch.target_labels i.desc)
         then found := true))
    instrs;
  !found

let absorb ?(can_strip = fun _ -> true) ~(join : label) ~(typ : functype)
    ~bodies ~rest () =
  if typ.params <> [||] then None
  else
    let stripped = List.map (strip_exit ~can_strip ~join:join.desc) bodies in
    let bodies' =
      List.map2 (fun s b -> Option.value s ~default:b) stripped bodies
    in
    let exits = List.exists Option.is_some stripped in
    let used = targets join.desc (List.concat bodies' @ rest) in
    if exits || typ.results <> [||] || used then
      Some ((if used then Some join else None), bodies')
    else None

(* All but the last element of a list, and the last one. *)
let rec split_last = function
  | [] -> None
  | [ x ] -> Some ([], x)
  | x :: r -> (
      match split_last r with
      | Some (init, last) -> Some (x :: init, last)
      | None -> None)

let void = { params = [||]; results = [||] }

let same_heaptype (a : heaptype) (b : heaptype) =
  match (a, b) with
  | Type x, Type y | Exact x, Exact y -> String.equal x.desc y.desc
  | Func, Func
  | NoFunc, NoFunc
  | Exn, Exn
  | NoExn, NoExn
  | Cont, Cont
  | NoCont, NoCont
  | Extern, Extern
  | NoExtern, NoExtern
  | Any, Any
  | Eq, Eq
  | I31, I31
  | Struct, Struct
  | Array, Array
  | None_, None_ ->
      true
  | _ -> false

let same_valtype (a : valtype) (b : valtype) =
  match (a, b) with
  | I32, I32 | I64, I64 | F32, F32 | F64, F64 | V128, V128 -> true
  | Alias x, Alias y -> String.equal x.desc y.desc
  | Ref r1, Ref r2 -> r1.nullable = r2.nullable && same_heaptype r1.typ r2.typ
  | _ -> false

(* A leading statement that consumes [k >= 1] stack values directly from holes
   and binds or drops each: [let x = _;], [_ = _;], or a multi-binding
   [let (x, _) = _;] / [let (x, _) = (_, _);]. Returned in top-of-stack-first
   order (the order Wasm pops them). *)
let hole_let_bindings (stmt : location instr) =
  let is_hole (e : location instr) =
    match e.desc with Hole -> true | _ -> false
  in
  match stmt.desc with
  | Let ([ b ], Some e) when is_hole e -> Some [ b ]
  | Let ((_ :: _ as bs), Some e)
    when is_hole e
         ||
         match e.desc with
         | Sequence hs ->
             List.length hs = List.length bs && List.for_all is_hole hs
         | _ -> false ->
      Some (List.rev bs)
  | _ -> None

(* Absorb leading [let x = _;] / [_ = _;] statements at the start of a
   structured [try] arm into [arm_params] and [arm_ref_bind]. Only bindings
   whose types match [arm_types] (so a widened local annotation stays explicit)
   and whose names are distinct are absorbed; partial payload binds stay in the
   body since the surface syntax binds either all payload slots or none. *)
let absorb_arm_bindings (arm : location trycatch_arm) =
  let n_total = Array.length arm.arm_types in
  if n_total = 0 then arm
  else
    let n_payload = if arm.arm_ref then n_total - 1 else n_total in
    let rec check_step seen idx acc = function
      | [] -> Some (seen, idx, acc)
      | (id_opt, ty_opt) :: rest ->
          if idx < 0 then None
          else
            let ty_ok =
              match ty_opt with
              | None -> true
              | Some ty -> same_valtype ty arm.arm_types.(idx)
            in
            let name_ok, seen' =
              match id_opt with
              | None -> (true, seen)
              | Some (id : ident) ->
                  if List.mem id.desc seen then (false, seen)
                  else (true, id.desc :: seen)
            in
            if ty_ok && name_ok then
              check_step seen' (idx - 1) (id_opt :: acc) rest
            else None
    in
    let rec peel seen idx acc stmts =
      if idx < 0 then (acc, stmts)
      else
        match stmts with
        | s :: rest -> (
            match hole_let_bindings s with
            | Some bs -> (
                match check_step seen idx acc bs with
                | Some (seen', idx', acc') -> peel seen' idx' acc' rest
                | None -> (acc, stmts))
            | None -> (acc, stmts))
        | [] -> (acc, stmts)
    in
    let acc, rest = peel [] (n_total - 1) [] arm.arm_body.desc in
    (* [acc] is in bottom-to-top order (last popped = lowest index is at head). *)
    let count = List.length acc in
    if count = n_total then
      let arm_params, arm_ref_bind =
        if arm.arm_ref then
          match List.rev acc with
          | ref_b :: rev_payload ->
              let params =
                if n_payload > 0 && Option.is_some arm.arm_tag then
                  Some (no_loc (List.rev rev_payload))
                else None
              in
              (params, Some ref_b)
          | [] -> assert false
        else if n_payload > 0 && Option.is_some arm.arm_tag then
          (Some (no_loc acc), None)
        else (None, None)
      in
      {
        arm with
        arm_params;
        arm_ref_bind;
        arm_body = { arm.arm_body with desc = rest };
      }
    else if arm.arm_ref then
      (* Could not bind all payload values; try absorbing just the top [&exn]. *)
      match arm.arm_body.desc with
      | s :: rest -> (
          match hole_let_bindings s with
          | Some [ ((id_opt, _) as b) ] -> (
              match check_step [] (n_total - 1) [] [ b ] with
              | Some _ ->
                  {
                    arm with
                    arm_ref_bind = Some id_opt;
                    arm_body = { arm.arm_body with desc = rest };
                  }
              | None -> arm)
          | _ -> arm)
      | [] -> arm
    else arm

let rec rewrite_instr ~can_strip (i : location instr) : location instr =
  (* Inner constructs first: whether an arm reaches its end depends on how
     the constructs ending it are recovered. *)
  let d =
    Ast_utils.map_desc ~instr:(rewrite_instr ~can_strip)
      ~block:(rewrite_list ~can_strip) i.desc
  in
  let desc =
    match d with
    | Dispatch ({ label = None; _ } as r) when r.typ = void -> (
        match split_last r.arms with
        | Some (arms, last) ->
            Dispatch
              {
                r with
                arms =
                  List.map
                    (fun (l, (b : (_, location) annotated)) ->
                      (l, { b with desc = mark_fallthrough b.desc }))
                    arms
                  @ [ last ];
              }
        | None -> d)
    | Match ({ label = None; _ } as r) when r.typ = void ->
        Match
          {
            r with
            arms =
              List.map
                (fun (p, (b : (_, location) annotated)) ->
                  (p, { b with desc = mark_fallthrough b.desc }))
                r.arms;
          }
    | TryCatch r -> (
        match split_last r.arms with
        | Some (arms, last) ->
            let body a b = { a with arm_body = { a.arm_body with desc = b } } in
            let arms =
              List.map
                (fun a ->
                  let b = a.arm_body.desc in
                  match r.label with
                  | Some j -> (
                      match strip_exit ~can_strip ~join:j.desc b with
                      | Some b' -> body a b'
                      | None -> body a (mark_fallthrough b))
                  | None -> body a (mark_fallthrough b))
                arms
            in
            let arms = List.map absorb_arm_bindings (arms @ [ last ]) in
            (* The label stays only if something still branches to it. *)
            let label =
              match r.label with
              | Some j
                when targets j.desc
                       (r.block.desc
                       @ List.concat_map (fun a -> a.arm_body.desc) arms) ->
                  Some j
              | _ -> None
            in
            TryCatch { r with label; arms }
        | None -> d)
    | _ -> d
  in
  let i = if desc == i.desc then i else { i with desc } in
  match absorb_exit ~can_strip i with Some i' -> i' | None -> i

and rewrite_list ~can_strip l = Ast_utils.smart_map (rewrite_instr ~can_strip) l

(* A block whose whole content is a [match] or [dispatch] is its exit block
   when {!absorb} says so (or, when unlabelled, when it carries a result type
   and no parameters). *)
and absorb_exit ~can_strip (i : location instr) =
  match i.desc with
  | Block
      {
        label = None;
        typ;
        block = { desc = [ ({ desc = Dispatch d; _ } as c) ]; _ };
      }
    when d.label = None && d.typ = void && typ.params = [||]
         && typ.results <> [||]
         && Wax_wasm.Hints.is_empty i.hints
         && Wax_wasm.Hints.is_empty c.hints ->
      Some { i with desc = Dispatch { d with typ } }
  | Block
      {
        label = None;
        typ;
        block = { desc = [ ({ desc = Match m; _ } as c) ]; _ };
      }
    when m.label = None && m.typ = void && typ.params = [||]
         && typ.results <> [||]
         && Wax_wasm.Hints.is_empty i.hints
         && Wax_wasm.Hints.is_empty c.hints ->
      Some { i with desc = Match { m with typ } }
  | Block
      {
        label = Some join;
        typ;
        block = { desc = [ ({ desc = Dispatch d; _ } as c) ]; _ };
      }
    when d.label = None && d.typ = void
         && Wax_wasm.Hints.is_empty i.hints
         && Wax_wasm.Hints.is_empty c.hints
         && not
              (List.exists (fun ((l : label), _) -> l.desc = join.desc) d.arms)
    -> (
      match split_last d.arms with
      | None -> None
      | Some (arms, (last_label, last_body)) -> (
          (* The index, the last arm, and the case labels themselves. *)
          let rest =
            d.index
            :: no_loc_instr
                 (Br_table (d.cases @ [ d.default ], None, no_loc_instr Hole))
            :: last_body.desc
          in
          match
            absorb ~can_strip ~join ~typ
              ~bodies:
                (List.map
                   (fun (_, (b : (_, location) annotated)) -> b.desc)
                   arms)
              ~rest ()
          with
          | Some (label, bodies) ->
              Some
                {
                  i with
                  desc =
                    Dispatch
                      {
                        d with
                        label;
                        typ;
                        arms =
                          List.map2
                            (fun (l, (b : (_, location) annotated)) desc ->
                              (l, { b with desc }))
                            arms bodies
                          @ [ (last_label, last_body) ];
                      };
                }
          | None -> None))
  | Block
      {
        label = Some join;
        typ;
        block = { desc = [ ({ desc = Match m; _ } as c) ]; _ };
      }
    when m.label = None && m.typ = void
         && Wax_wasm.Hints.is_empty i.hints
         && Wax_wasm.Hints.is_empty c.hints -> (
      match
        absorb ~can_strip ~join ~typ
          ~bodies:
            (List.map (fun (_, (b : (_, location) annotated)) -> b.desc) m.arms)
          ~rest:(m.scrutinee :: m.default.desc)
          ()
      with
      | Some (label, bodies) ->
          Some
            {
              i with
              desc =
                Match
                  {
                    m with
                    label;
                    typ;
                    arms =
                      List.map2
                        (fun (p, (b : (_, location) annotated)) desc ->
                          (p, { b with desc }))
                        m.arms bodies;
                  };
            }
      | None -> None)
  | _ -> None

let rec field_desc ~can_strip (f : location modulefield) =
  let map_fields =
    List.map (fun (a : (location modulefield, _) Ast.annotated) ->
        { a with desc = field_desc ~can_strip a.desc })
  in
  match f with
  | Func ({ body = label, instrs; _ } as r) ->
      Func { r with body = (label, rewrite_list ~can_strip instrs) }
  | Conditional ({ then_fields; else_fields; _ } as r) ->
      Conditional
        {
          r with
          then_fields = { then_fields with desc = map_fields then_fields.desc };
          else_fields =
            Option.map
              (fun (b :
                     ( (location modulefield, location) Ast.annotated list,
                       location )
                     Ast.annotated) -> { b with desc = map_fields b.desc })
              else_fields;
        }
  | ( Type _ | Type_alias _ | Module_annotation _ | Import _ | Import_group _
    | Global _ | Tag _ | Memory _ | Data _ | Table _ | Elem _ ) as f ->
      f

let module_ ?(can_strip = fun _ -> true) (m : location module_) :
    location module_ =
  List.map
    (fun (a : (location modulefield, location) Ast.annotated) ->
      { a with desc = field_desc ~can_strip a.desc })
    m
