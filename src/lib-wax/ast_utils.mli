val map_instr : ('a -> 'b) -> 'a Ast.instr -> 'b Ast.instr
(** [map_instr f instr] applies the function [f] to the info field of [instr]
    and recursively applies it to all nested instructions. *)

val smart_map : ('a -> 'a) -> 'a list -> 'a list
(** Share-preserving [List.map]: returns the input list itself (physically) when
    [f] leaves every element unchanged ([==]), so an untouched list is not
    reallocated. *)

val smart_opt : ('a -> 'a) -> 'a option -> 'a option
(** Share-preserving [Option.map] (see {!smart_map}). *)

val map_desc :
  instr:('i Ast.instr -> 'i Ast.instr) ->
  block:('i Ast.instr list -> 'i Ast.instr list) ->
  'i Ast.instr_desc ->
  'i Ast.instr_desc
(** Structurally rebuild an [instr_desc], rewriting each nested operand with
    [instr] and each nested statement list with [block], but returning the
    original desc (physically) when nothing changed. Lets a rewrite pass that
    leaves a subtree untouched allocate nothing for it. *)

val sub_instrs : 'info Ast.instr -> 'info Ast.instr list
(** [sub_instrs i] is the instructions immediately nested within [i] (its
    operands and block bodies), in source order — the order the typer visits
    them, which the conditional-compilation plan ([Typing.plan_shape]) relies
    on. *)

val iter_instr : ('info Ast.instr -> unit) -> 'info Ast.instr -> unit
(** [iter_instr f i] applies [f] to [i] and, recursively, to every instruction
    nested within it. Unlike {!map_instr}, [f] receives the whole node (so it
    can inspect the [desc]), not just the info field. *)

val reaches_end : 'info Ast.instr list -> bool
(** [reaches_end l] is whether the statement list [l] can reach its end, judged
    from its last statement as written: [false] only when that statement
    certainly does not complete (a branch, [return], [become], [throw],
    [throw_ref], [unreachable], or an unlabelled [if]/[else], [do], [match],
    [dispatch] or [try] none of whose exits is reachable by the same test). The
    compiler and the decompiler both decide with it whether an arm gets a branch
    to its construct's exit block, so that a round trip gives back the same
    code. *)

val ends_in_fallthrough : 'info Ast.instr list -> bool
(** Whether an arm body ends in [fallthrough;]. *)

val arm_exits : 'info Ast.instr list -> bool
(** [arm_exits body] is whether an arm other than the last one leaves its
    construct when it reaches its end: it does not end in [fallthrough;] and
    {!reaches_end} holds. *)

val strip_fallthrough : 'info Ast.instr list -> 'info Ast.instr list
(** An arm body without its trailing [fallthrough;], if any. *)

val needs_exit_block :
  label:Ast.label option ->
  typ:Ast.functype ->
  'info Ast.instr list list ->
  bool
(** [needs_exit_block ~label ~typ bodies] is whether a [match] or [dispatch] is
    lowered with an exit block around its nested blocks: when it has a label or
    a result type, or when one of its arms other than the last one ([bodies])
    exits ({!arm_exits}). *)

val lower_dispatch :
  ?exit:
    (('info Ast.instr list, Ast.location) Ast.annotated -> 'info Ast.instr list) ->
  block_info:'info ->
  join:(Ast.label * Ast.functype) option ->
  index:'info Ast.instr ->
  cases:Ast.label list ->
  default:Ast.label ->
  arms:(Ast.label * ('info Ast.instr list, Ast.location) Ast.annotated) list ->
  unit ->
  'info Ast.instr list
(** [lower_dispatch] desugars a [dispatch] to its
    nested-block-around-a-[br_table] form: a list of the outermost case block
    followed by the last arm's trailing body (see the implementation), inside
    the exit block [join] when there is one. An arm other than the last one that
    exits ({!arm_exits}) is lowered by [exit] (by default, its body followed by
    a branch to [join]); the others lose their [fallthrough;]. It is the inverse
    of {!Recover_dispatch} and is used by both type checking and Wax-to-Wasm
    conversion. *)

val max_dispatch_key : int
(** The largest key accepted in a keyed [dispatch] or [br_table] bracket. *)

val sparse_keys :
  Ast.label list -> Ast.label -> (Ast.dispatch_key * Ast.label) list option
(** [sparse_keys cases default] is the keyed spelling of the table [cases] of a
    [dispatch] or [br_table] with default [default], when it reads better: when
    most of the table goes to the default, which the keyed form leaves out.
    [None] when the last entry is the default (as the keyed form would drop it
    and so shorten the table) or its index exceeds {!max_dispatch_key}. *)

val synthetic_loop_label : string
(** Placeholder loop label used only in the discarded type-check lowering (the
    name never reaches emitted Wat; see {!lower_while} and [To_wasm]). *)

val lower_while :
  block_info:'info ->
  fresh_loop:Ast.label ->
  label:Ast.label option ->
  cond:'info Ast.instr ->
  step:'info Ast.instr option ->
  block:'info Ast.instr list ->
  'info Ast.instr list
(** [lower_while] desugars a leading-test [while C { B }] to
    ['L: loop { if C { B; br 'L; } }]. A continue-expression [step] runs at the
    end of every iteration: an unlabelled loop appends it to the body; a
    labelled loop wraps the body in a block (the continue target) so a
    [continue] runs the step before the [fresh_loop] back-edge. Inverse of the
    [while] case of {!Recover_loops}; used by both type checking and Wax-to-Wasm
    conversion. *)

val logical_shape :
  Ast.logical -> 'info Ast.instr -> ('info Ast.instr * 'info Ast.instr) option
(** [logical_shape op i] is [Some (a, b)] when [i] is an [if] that [a && b] (or
    [a || b], depending on [op]) stands for (see {!Ast.logical}), whatever its
    marker: no label, no parameter, an [i32] result or none (a check may drop it
    as redundant), and the branches [{ b }] and [{ 0 }] (or [{ 1 }] and
    [{ b }]). *)

val lower_match :
  ?exit:
    (('info Ast.instr list, Ast.location) Ast.annotated -> 'info Ast.instr list) ->
  arm_info:(Ast.location -> 'info) option ->
  block_info:'info ->
  join:(Ast.label * Ast.functype) option ->
  labels:Ast.label list ->
  scrutinee:'info Ast.instr ->
  arms:
    (Ast.match_pattern * ('info Ast.instr list, Ast.location) Ast.annotated)
    list ->
  default:('info Ast.instr list, Ast.location) Ast.annotated ->
  unit ->
  'info Ast.instr list
(** [lower_match] desugars a [match] to a nested type-test ladder: the scrutinee
    is evaluated once and threaded through a [br_on_cast]/[br_on_null] chain in
    the innermost block, each test branching out to its arm's block (carrying
    the narrowed value), with the arm body just after that block and an outer
    void [escape] block past all the bodies. [labels] supplies [n+1] fresh block
    labels — one per arm in order, then the escape label. It is the inverse of
    {!Recover_match} and is used by both type checking and Wax-to-Wasm
    conversion. When there is an exit block [join], it wraps the whole ladder
    and the default, and the arms are lowered as for {!lower_dispatch}.

    [arm_info], when given, makes the block that ends after an arm's body carry
    that arm's location (through [arm_info]) instead of [block_info], so the
    typer reports a value that arm leaves or lacks at the arm. *)

val lower_trycatch :
  exit:
    (('info Ast.instr list, Ast.location) Ast.annotated -> 'info Ast.instr list)
    option ->
  arm_info:(Ast.location -> 'info) option ->
  block_info:'info ->
  join:Ast.label ->
  arm_labels:Ast.label list ->
  typ:Ast.functype ->
  block:('info Ast.instr list, Ast.location) Ast.annotated ->
  arms:'info Ast.trycatch_arm list ->
  'info Ast.instr
(** [lower_trycatch] desugars a structured [try] to [try_table] plus a block
    ladder: one block per arm (the first innermost, its result type the arm's
    entry stack) inside the [join] block, the [try_table] innermost with one
    catch clause per arm, arm bodies as trailing code, each arm but the last one
    that exits ({!arm_exits}) ending in a [br] to [join] (or lowered by [exit],
    as for {!lower_dispatch}), and the body's completion escaping with a [br] to
    [join] carrying the try's value. [arm_labels] supplies one fresh label per
    arm; [join] is the try's own label when it has one. It is the exact inverse
    of {!Recover_trycatch} and is used by Wax-to-Wasm conversion.

    [arm_info], when given, makes the block that ends after an arm's body carry
    that arm's location (through [arm_info]) instead of [block_info], so the
    typer reports a value that arm leaves or lacks at the arm. *)

val map_modulefield : ('a -> 'b) -> 'a Ast.modulefield -> 'b Ast.modulefield
(** [map_modulefield f modulefield] applies the function [f] to the info field
    of instructions within [modulefield] and returns a new [modulefield]. *)

val map_modulefield_instr :
  ('info Ast.instr -> 'info Ast.instr) ->
  'info Ast.modulefield ->
  'info Ast.modulefield
(** [map_modulefield_instr fi modulefield] rewrites each instruction ROOT the
    field holds (a function body's statements, an initializer, a segment offset)
    with [fi], which owns the recursion into that root's operands — the
    rewriting counterpart of {!iter_module_instr}'s field walk. A field's
    attribute values are left alone (they are always location-annotated). *)

val iter_fields :
  (('info Ast.modulefield, Ast.location) Ast.annotated -> unit) ->
  'info Ast.module_ ->
  unit

val field_roots : 'info Ast.modulefield -> 'info Ast.instr list
(** The instruction roots a field holds, in source order: a function body's
    statements, an initializer, a segment or table init and its offset. A
    [Conditional] has none of its own (its nested fields are reached through the
    field walk). *)

val iter_module_instr : ('info Ast.instr -> unit) -> 'info Ast.module_ -> unit
(** [iter_module_instr f m] applies [f] to every instruction in [m] — each
    field's operands and bodies, and everything nested within them (including
    through conditionals). *)

type binop_kind = [ `Shift | `Arith | `Bitwise | `Comparison ]
(** The precedence class of a binary operator, shared by the [precedence] lint
    ({!Typing}) and the Wax printer ({!Output}) so the parentheses the printer
    emits match exactly the operator mixes the lint would flag. *)

val binop_kind : Ast.binop -> binop_kind
(** [binop_kind op] is the precedence class of [op]. *)

val confusing_precedence : binop_kind -> binop_kind -> bool
(** [confusing_precedence outer inner] is whether a binary operator of kind
    [outer] whose operand is a binary operator of kind [inner] is a precedence
    footgun — a shift mixed with arithmetic, or a comparison mixed with a
    bitwise operator. Symmetric. *)

val import_name : Ast.import_decl -> (string, Ast.location) Ast.annotated
(** [import_name decl] is the name [decl] is imported under: its [import_as]
    override if present, else the Wax name [decl.id]. *)
