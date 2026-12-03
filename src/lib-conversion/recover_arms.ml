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
            let arms = arms @ [ last ] in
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
