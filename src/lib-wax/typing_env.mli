(** The naming/context layer shared by the type checker and its extracted passes
    ({!Typing_lint}, {!Typing_suggest}): the typed-tree annotation types, the
    resolved-reference and member-completion sinks, the name tables
    ({!Namespace} / {!Tbl}), the type and module contexts, the error-free
    accessor variants the lint/suggest code reads through, and the source-slice
    utilities the quick fixes build edits from. Its concrete types are
    re-exported by {!Typing} through type equations, so external consumers keep
    seeing them as [Wax_lang.Typing.reference] etc. *)

module Cond = Wax_wasm.Cond_solver

type typed_module_annotation = Ast.storagetype option array * Ast.location
(** The resolved per-node annotation of the typed tree: the storage types a node
    leaves on the stack, plus its span. *)

type inferred_module_annotation =
  Infer.inferred_type Infer.Cell.t array * Ast.location
(** As {!typed_module_annotation}, but before the inference cells are resolved
    to storage types — the form the editor reads. *)

type hover_target =
  | Value_type of Infer.inferred_valtype
  | Type_def of Ast.subtype
  | Alias_def of (Ast.location * Ast.valtype) list
      (** What a resolved reference summarises for a hover on a name that is not
          itself an expression: a variable's type, a referenced type's
          definition, or a type alias's definitions (each that a configuration
          picks), by location. *)

type reference = {
  use : Ast.location;
  definitions : Ast.location list;
  hover : hover_target option;
}
(** A resolved name/label reference: a use span, the definition span(s) it binds
    to (several only under conditional compilation), and an optional hover
    summary. *)

type resolve_sink = reference list ref option
(** Where name/label references are accumulated for the editor; [None] disables
    recording (an ordinary compile). *)

val is_source : Ast.location -> bool
(** Whether a location is a genuine source span (not a synthesized node's
    [Ast.dummy_loc]). *)

val same_span : Ast.location -> Ast.location -> bool
(** Whether two locations cover the same byte range. *)

val expression_type_opt : ('b array * 'c) Ast.instr -> 'b option
(** The single inference cell an instruction leaves on the stack, or [None] if
    it is not a one-value expression. The error-free counterpart of the typer's
    [expression_type]: a lint/suggest site reads it silently and skips
    otherwise, never emitting the duplicate diagnostic the typer already owns.
*)

val ref_none_valtype : nullable:bool -> Infer.inferred_valtype
(** The precomputed value type [&?none] / [&none] (the nullable / non-nullable
    bottom reference), built without a type context. *)

val standalone_valtype :
  Infer.inferred_type Infer.Cell.t -> Infer.inferred_valtype option
(** The concrete value type an inference cell stands for on its own, or [None]
    when it has none yet. Pure and context-free (its only reference result is
    the built-in [None_] bottom); the typer's ctx-threading [standalone_valtype]
    delegates here. *)

val record_pun : Ast.location list ref option -> Ast.location -> unit
(** Record a punned struct-literal field's span, for the editor's rename. *)

val record_members :
  (Ast.location * Members.member_receiver) list ref option ->
  Ast.location ->
  Members.member_receiver ->
  unit
(** Record, at a struct field access, the field's span and the receiver it is
    on, for member completion. *)

val record_reference :
  ?hover:hover_target option ->
  resolve_sink ->
  Ast.location ->
  Ast.location list ->
  unit
(** Record a use -> definition(s) reference (dropping synthesized and
    self-referential definitions). *)

module StringSet : Set.S with type elt = string
module IntSet : Set.S with type elt = int
module StringMap : Map.S with type key = string

val ( let*@ ) : 'a option -> ('a -> 'b option) -> 'b option
val ( let+@ ) : 'a option -> ('a -> 'b) -> 'b option

val ( let>@ ) : 'a option -> ('a -> unit) -> unit
(** The option let-operators: bind through [Some] / map the payload / run an
    effect only when [Some]. *)

(** A name table holding one binding per name: a run of the typer is one
    configuration, so a branch it does not select registers nothing. Only the
    type is exposed here; the operations live in {!Typing}'s [Namespace] (they
    emit diagnostics through its [Error]). *)
module Namespace : sig
  type t = {
    tbl : (string, string * Ast.location) Hashtbl.t;
    links : resolve_sink;
  }
end

(** A name-keyed table layered over a {!Namespace}, tracking references (for the
    unused lints) and an optional hover summary. Only the type is exposed here;
    the operations live in {!Typing}'s [Tbl]. *)
type origin =
  | Root  (** a module-level context: an initializer, a segment, an import *)
  | From_function of string
  | From_type of string  (** a type definition's own components *)
  | Ignored  (** not a source reference; do not record *)
(** Where a name resolution is made from, for the reachability analysis behind
    the [unused-field] warning. *)

module Tbl : sig
  type 'a t = {
    kind : string;
    namespace : Namespace.t;
    tbl : (string, 'a) Hashtbl.t;
    used : (string, origin) Hashtbl.t;
    recorded : (string * origin, unit) Hashtbl.t;
    current : origin ref;
    hover : string -> 'a -> hover_target option;
  }
end

type types = (Wax_wasm.Types.ref_index * Ast.subtype) Tbl.t
(** The module's type table: each name to its interned index and subtype. *)

type alias = {
  alias_name : Ast.ident;
  alias_typ : Ast.valtype;
  conditional : bool;
  poisoned : bool;
  mutable used : bool;
}
(** A value-type alias definition, [type t = v;] (see [typing_env.ml]). *)

type type_context = {
  internal_types : Wax_wasm.Types.t;
  types : (Wax_wasm.Types.ref_index * Ast.subtype) Tbl.t;
  aliases : alias Tbl.t;
  written : (string, Ast.subtype) Hashtbl.t;
  features : Wax_utils.Feature.set;
  mutable subtyping_info_cache : Wax_wasm.Types.subtyping_info option;
}
(** The module-wide type space and its memoised subtyping info (see the field
    comments in [typing_env.ml]). *)

val unalias : type_context -> Ast.valtype -> Ast.valtype
(** [unalias ctx t] is [t] with an alias use replaced by the value type it
    stands for, as its definition writes it; an unknown or cyclic alias is kept
    (it was reported). *)

type missing_batch = {
  mutable hole_reported : bool;
  hole_actual : int;
  hole_expected : int;
}

(** What the consumer of an ascribed hole [(_ : t)] demands of the value the
    hole stands for, which the ascription grounds without consuming. Set by the
    consumer around the typing of an operand that is itself an ascribed hole. *)
type hole_demand =
  | Hole_default
      (** Any other consumer, such as [ref.is_null] or a drop, which pass
          nothing on: a reference is checked up to nullability, and a bottom
          ascription not at all. *)
  | Hole_eq
      (** An operand of [ref.eq]: a bottom ascription's value must be an [eq]
          reference. *)
  | Hole_expected of Infer.inferred_type Infer.Cell.t
      (** Checked against this expected type: the value must fit it too. *)
  | Hole_bound
      (** Bound to a local, or left on the stack, at the ascribed type. *)
  | Hole_non_null
      (** The operand of a conversion to a non-null [&any] or [&extern] whose
          result is passed on where a non-null reference is required: as for
          [Hole_cast], and the value must be non-null, as the conversion keeps
          its nullability. *)
  | Hole_cast  (** The operand of a cast, a type test or a conversion. *)

type module_context = {
  diagnostics : Wax_utils.Diagnostic.context;
  warn_unused : bool;
  simplify : bool;
  suggest : bool;
  select : Ast.location -> bool;
      (* The branch this run types at each conditional annotation, by the
         conditional's own span ([true] = then). Fixed ahead of typing by the
         module's {!Wax_wasm.Cond_plan}, so the run is one configuration that
         EXISTS: the selected branch is typed spliced against the enclosing
         pending stack, the other is left for the run that owns it and stitched
         in by [Typing.f_infer]. *)
  faithful : bool;
  alias_variants : (string, Ast.valtype list) Hashtbl.t;
      (* Each alias defined under a conditional annotation, with its definition
         in every branch: for the runs that build a module lowered as one for
         every configuration, empty otherwise. *)
  receiver_types : (int * int, string) Hashtbl.t;
      (* By the span of the receiver of a struct or array access, the type the
         access names, in a module lowered as one for every configuration: of
         the types the receiver has in the configurations, the one the others
         are subtypes of. Filled, as [alias_variants], only for the runs that
         build such a module. *)
  declared_choices : (int * int, Ast.valtype) Hashtbl.t;
      (* By its span, the type an inferred declaration takes in every
         configuration, which a run building a module lowered as one for every
         configuration types it with. Filled, as [alias_variants], only for
         those runs. *)
  withheld : (int * int, unit) Hashtbl.t;
      (* The spans of the choices above (a widened cast source, a receiver
         type, a declared type) this run does not apply. *)
  applied_choices :
    ((int * int) * (Wax_utils.Diagnostic.context -> unit)) list ref;
      (* The choices above this run applied that make a value wider than in
         the configuration, by span, each with how to report it as having no
         single form. *)
  type_context : type_context;
  types : (Wax_wasm.Types.ref_index * Ast.subtype) Tbl.t;
  functions : (Wax_wasm.Types.Id.t * string * bool) option Tbl.t;
  globals : (bool * Infer.inferred_valtype option) Tbl.t;
  import_globals : (bool * Infer.inferred_valtype option) Tbl.t;
  assigned_globals : (string, unit) Hashtbl.t;
  global_values : (string, int32) Hashtbl.t;
      (* The value of each immutable [i32] global whose initializer is a
         constant the typer can evaluate (a literal, another such global, or
         [+]/[-]/[*] of them), by name, in this configuration: what a keyed
         [dispatch] or [br_table] bracket resolves a constant key to. *)
  cast_traps_reported : (int * int, unit) Hashtbl.t;
  canonical_type_references : (origin * Wax_wasm.Types.Id.t) list ref;
  origin : origin ref;
  tags : Ast.functype Tbl.t;
  memories : (int * [ `I32 | `I64 ]) Tbl.t;
  datas : unit Tbl.t;
  tables : ([ `I32 | `I64 ] * Ast.reftype) Tbl.t;
  elems : Ast.reftype Tbl.t;
  structs_by_fields : (string, Ast.ident option) Hashtbl.t;
  not_expression_reported : (int * int, unit) Hashtbl.t;
  mutable locals : (Infer.inferred_valtype option * Ast.location) StringMap.t;
  mutable initialized_locals : StringSet.t;
  mutable deferred_uninit : Ast.ident list ref list;
  polymorphic_values : Infer.inferred_type Infer.Cell.t list ref;
  hole_demand : hole_demand ref;
  missing_holes : (Infer.inferred_type Infer.Cell.t * missing_batch) list ref;
  unresolved_label : bool ref;
  read_locals : IntSet.t ref;
  local_decls : Ast.ident list ref;
  used_labels : IntSet.t ref;
  deferred_lints : (unit -> unit) list ref;
  loop_labels : IntSet.t ref;
  arm_exits : (int * int, Ast.location) Hashtbl.t;
  label_decls : Ast.ident list;
  assigned_locals : StringSet.t;
  control_types :
    (Ast.label option * Infer.inferred_type Infer.Cell.t array) list;
  return_types : Infer.inferred_type Infer.Cell.t array;
  resolve_links : resolve_sink;
  divergent : (Ast.location * Infer.collecting) option ref;
      (** The construct that an expression-position inference last found never
          to complete (nothing reaching its exit), with its result cell's
          record, for [block_contents] to tell a trailing one from a void one.
      *)
  pun_spans : Ast.location list ref option;
  member_completions : (Ast.location * Members.member_receiver) list ref option;
}
(** The per-module type-checking context: diagnostics and run configuration, the
    module-wide type and name tables, the per-function state (reset on entry to
    each function), the run's branch selection, and the editor sinks. See the
    field comments in [typing_env.ml]. *)

val source_slice : module_context -> Ast.location -> string option
(** The source text a location spans, or [None] when unavailable / out of range.
*)

val span : Lexing.position -> Lexing.position -> Ast.location
(** The location running from one position to another. *)

val deletion_edit : Ast.location -> Wax_utils.Diagnostic.edit
(** A machine-applicable edit that removes the given span. *)

val blank_comments : string -> string
(** [s] with every comment blanked to spaces (newlines kept), so a delimiter
    inside a comment is never mistaken for real syntax by the source-scanning
    suggestions. *)
