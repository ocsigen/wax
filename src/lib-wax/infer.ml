(* The inferred-type lattice used while type checking ([inferred_type]), the
   mutable union-find cells that carry it ([Cell]), and the shared output
   printers and type aliases built on top. [infer.mli] documents the interface
   and keeps [Cell.t] abstract. *)

open Ast

module Output = struct
  include Output

  let valtype_string t =
    String.trim (Wax_utils.Printer.run_string (fun pp -> Output.valtype pp t))

  let comptype_string t =
    String.trim (Wax_utils.Printer.run_string (fun pp -> Output.comptype pp t))

  let fieldtype_string f =
    String.trim (Wax_utils.Printer.run_string (fun pp -> Output.fieldtype pp f))

  let instr_string i =
    String.trim (Wax_utils.Printer.run_string (fun pp -> Output.instr pp i))
end

module Cell = struct
  type 'a state = Link of 'a t | Root of 'a

  (* A [shared] cell is a constant many nodes hold ([i32_cell] and kin): it is
     never linked into another class and its value never changes, so unifying
     a value with it cannot retype every other node that holds it. *)
  and 'a t = { mutable state : 'a state; shared : bool }

  let make v = { state = Root v; shared = false }
  let make_shared v = { state = Root v; shared = true }

  (* The root of [node]'s class, compressing the path to it as a side effect:
     every link followed is repointed straight at the root. *)
  let rec representative node =
    match node.state with
    | Root _ -> node
    | Link next ->
        let root = representative next in
        if next != root then node.state <- Link root;
        root

  let get node =
    let root = representative node in
    (* [representative] returns a root, so the [Link] case cannot arise. *)
    match root.state with
    | Root v -> v
    | Link _ -> assert false

  (* A shared root keeps its value, and the other class takes [new_val] without
     being linked to it. *)
  let merge t1 t2 new_val =
    let root1 = representative t1 in
    let root2 = representative t2 in
    let update root = if not root.shared then root.state <- Root new_val in
    if root1 == root2 then update root1
    else if root1.shared || root2.shared then begin
      update root1;
      update root2
    end
    else begin
      root1.state <- Link root2;
      root2.state <- Root new_val
    end

  let set t new_val =
    let root = representative t in
    if not root.shared then root.state <- Root new_val
end

module Internal = Wax_wasm.Types.Internal
module Simd = Wax_wasm.Simd

type inferred_valtype = {
  typ : valtype;
  internal : Internal.valtype;
  (* For a synthesized reference type that has no source name — a string's byte
     array, an inline function-type cast target — the referenced composite type.
     [typ] keeps the synthetic [<..>] name (so name-based type lookups still
     resolve it), but diagnostics render this composite type inline (e.g.
     [[mut i8]] or [fn(..) -> ..]) rather than the meaningless synthetic name.
     [None] for every other type. *)
  anon_comptype : comptype option;
  (* The value-type alias the type was declared with, when the value comes
     straight from a declaration written with one (a local, a parameter, a
     global, a field, a call result): the type stands for that alias in every
     configuration, so a declaration inferred from it can name the alias rather
     than the type it stands for in this one. [None] otherwise. *)
  alias : ident option;
}

type inferred_type =
  | Unknown
      (** The genuinely polymorphic type of a value taken off the stack of
          unreachable or branch-terminated code. No error has been reported for
          it: an instruction that needs its operand's concrete type to be
          compiled (a call, a field/array access, …) reports one when it meets
          an [Unknown] operand. *)
  | Error
      (** The recovery type of a value whose own typing already failed (a poison
          local/global read, an out-of-range value, an unresolved construction,
          …). An error has already been reported, so [Error] propagates silently
          — instructions treat it like [Unknown] but raise no further error. *)
  | UnknownRef
      (** A non-null reference of unknown heap type — the Wax counterpart of the
          Wasm [(ref bot)]. Produced when a reference is recovered from an
          otherwise-polymorphic value: [null!] / [br_on_null] on an [Unknown]
          operand or a bare [null]. Like [Unknown] it carries no concrete type
          (so it behaves exactly like [Unknown] everywhere — reporting an error
          at a compile-needs-the-type site), except that [subtype] knows it is a
          reference: a subtype of every reference type but of no numeric or
          vector type, so a numeric use of it is still rejected. *)
  | Null
  | Number
  | Int8
  | Int16
  | Int
  | LargeInt
    (* An integer literal too large for i32: it can still be i64, f32 or f64
         (a numeric literal narrowed by context), but never i32 — and it defaults
         to i64 rather than i32. Lets a decompiled out-of-range constant keep its
         width instead of overflowing. *)
  | Float
  | Valtype of inferred_valtype
  | Collecting of collecting
      (** Transient state of a fresh cell used as the result / branch-target
          type of a block whose result is being inferred (see
          [block_infer_general]). A value checked against such a cell (a [br]
          target value, or the fall-through) is recorded into [collected] rather
          than unified — [subtype] would otherwise assert on an unconstrained
          right-hand side. After the body is typed the list is joined by
          [val_lub] to give the result. The cell never escapes inference, so
          other uses treat it like [Unknown]. *)

and collecting = {
  mutable collected : (Ast.location option * inferred_type Cell.t) list;
      (** Each value reaching the block's exit (a [br]/[br_on_*] target value or
          the fall-through), paired with the location it was produced at when
          the caller has one, so a join failure can point at the offending exits
          ([None] otherwise). *)
  mutable exacts : (Ast.location option * inferred_type Cell.t) list;
      (** Snapshots of the natural types of values delivered by [br_if] (and
          other pass-through branches). Such a value continues on the stack
          typed as the block result, so — unlike an ordinary exit, which need
          only be a subtype — its type must equal the result exactly. Recorded
          before the delivery pins the live cell; used to keep the annotation
          unless every exact matches it, and to reject an inferred result that
          differs from one. *)
  declared : inferred_type Cell.t option;
      (** The single result type the block already carries while it is being
          inferred — a Wasm->Wax annotation under test, or [None] when omitted.
          A consumer that needs a concrete type, rather than an ordinary exit
          value (a [resume] handler reading its target label's type), resolves
          to it. *)
  mutable needed : bool;
      (** Set when [declared] is relied upon in a way the join cannot re-derive
          (e.g. read by a [resume] handler), forcing the annotation to be kept.
      *)
  mutable empty_exits : Ast.location list;
      (** Each REACHABLE exit that delivered NO value, anchored where an output
          underflow is anchored. Whether that is an error depends on the other
          exits — a block every exit of which delivers nothing is simply void —
          so it cannot be decided as the exit is met, and an [if] types one arm
          before the other. The inferer reports these once the body is typed,
          iff [collected] turned out non-empty. *)
  mutable divergent_tails : (Ast.location * collecting) list;
      (** The trailing constructs of the body, their result omitted, that never
          complete (nothing reaches their exit, their value going to an
          enclosing label), with their own cell's record: each takes the block's
          result once it is known, as it would from a concrete context, and so
          do its own. *)
}

(* Render an inferred type into a styled printer (colour theme + width supplied
   by the caller), so a type embedded in a diagnostic message shares that
   message's theme and layout. The flexible-literal families render as their own
   [Type]-styled words; concrete types delegate to the shared [Output]. *)
let rec output_inferred_type_styled ?(aliases = false) sp ty =
  let open Wax_utils in
  let word s = Styled_printer.print_styled sp Colors.Type s in
  match Cell.get ty with
  (* A block result still being inferred renders as the annotation under test (the
     type a reader, e.g. a mismatched [br]/catch, is checked against), not [any]. *)
  | Collecting { declared = Some d; _ } ->
      output_inferred_type_styled ~aliases sp d
  | Unknown | Error | Collecting _ -> word "any"
  | UnknownRef -> word "&_"
  | Null -> word "null"
  (* These flexible literal types render by the family they resolve to, distinct
     from one another and from the concrete valtypes: [number] is any numeric
     (i32/i64/f32/f64), [int] an integer (i32/i64), [large number] a numeric
     literal too big for i32 (i64/f32/f64, defaulting to i64 — float-capable, so
     it belongs to the [number] family, not [int]), [float] a float (f32/f64). *)
  | Number -> word "number"
  | Int -> word "int"
  | LargeInt -> word "large number"
  | Int16 -> word "i16"
  | Int8 -> word "i8"
  | Float -> word "float"
  | Valtype { anon_comptype = Some c; _ } -> Output.comptype_styled sp c
  | Valtype { alias = Some a; _ } when aliases ->
      Output.valtype_styled sp (Alias a)
  | Valtype ty -> Output.valtype_styled sp ty.typ

(* The plain-string rendering, for the stack/debug printers and the editor's
   hover string: run the styled renderer with an uncoloured theme. A value of an
   alias's type is named by the alias, which the reader wrote, rather than by
   the type it stands for in the configuration the typer is in. *)
let inferred_type_string ty =
  Wax_utils.Printer.run_string (fun p ->
      output_inferred_type_styled ~aliases:true
        (Wax_utils.Styled_printer.create ~printer:p
           ~theme:Wax_utils.Colors.no_color
           ~trivia:(Wax_utils.Trivia.empty ())
           ())
        ty)

(* [Unknown] (unreachable/branch), [Error] (recovery) and [UnknownRef] (a
   reference of unknown heap type) all stand for "no concrete type known". They
   behave identically except that an [Unknown]/[UnknownRef] operand still
   triggers a fresh diagnostic at a compile-needs-the-type site, whereas an
   [Error] operand stays silent. This predicate is for the many places that need
   only the common "type unknown" test. *)
let is_unknown_or_error ty =
  match Cell.get ty with Unknown | Error | UnknownRef -> true | _ -> false

(* The numeric value types, and shared cells holding them. A concrete base type
   is never re-resolved during inference (only floating cells are unified into a
   concrete type), so a base-type cell's value is invariant and one shared cell
   per type is safe — no need to reallocate one on every use. *)
let i32_valtype =
  { typ = I32; internal = I32; anon_comptype = None; alias = None }

let i64_valtype =
  { typ = I64; internal = I64; anon_comptype = None; alias = None }

let f32_valtype =
  { typ = F32; internal = F32; anon_comptype = None; alias = None }

let f64_valtype =
  { typ = F64; internal = F64; anon_comptype = None; alias = None }

(* Wrap a (fully resolved) value type in a fresh cell. *)
let valtype_cell v = Cell.make (Valtype v)
let i32_cell = Cell.make_shared (Valtype i32_valtype)
let i64_cell = Cell.make_shared (Valtype i64_valtype)
let f32_cell = Cell.make_shared (Valtype f32_valtype)
let f64_cell = Cell.make_shared (Valtype f64_valtype)
