(** The arms of a recovered [match], [dispatch] or [try]: the inverse of how
    {!Wax_lang.Ast_utils.lower_match} and its siblings lower an arm other than
    the last one. An arm that reaches its end leaves the construct, with a
    branch to its exit block, unless it ends in [fallthrough;]. *)

val module_ :
  ?can_strip:(Wax_lang.Ast.label -> bool) ->
  Wax_lang.Ast.location Wax_lang.Ast.module_ ->
  Wax_lang.Ast.location Wax_lang.Ast.module_
(** [module_ ?can_strip m] gives the [match], [dispatch] and [try] constructs
    the passes before it recovered, whose arms all run on into the next one, the
    meaning an arm has in Wax: an arm other than the last one that reaches its
    end gets [fallthrough;], an arm that ends in a branch to the construct's
    exit block loses it (when [can_strip] allows it — a branch that discards
    extra stack values must stay), and a block around a [match] or [dispatch]
    that is its exit block becomes part of it, its label the construct's when a
    branch still targets it. Each is decided on the final code with
    {!Wax_lang.Ast_utils.reaches_end}, the test the compiler uses to put the
    branch back, so that the code compiles back to the same instructions. Meant
    to run last, after {!Recover_match.module_}. *)

val mark_fallthrough :
  Wax_lang.Ast.location Wax_lang.Ast.instr list ->
  Wax_lang.Ast.location Wax_lang.Ast.instr list
(** [mark_fallthrough body] is [body] followed by [fallthrough;] when it can
    reach its end ({!Wax_lang.Ast_utils.reaches_end}): an arm that runs on into
    the next one. *)

val strip_exit :
  ?can_strip:(Wax_lang.Ast.label -> bool) ->
  join:string ->
  Wax_lang.Ast.location Wax_lang.Ast.instr list ->
  Wax_lang.Ast.location Wax_lang.Ast.instr list option
(** [strip_exit ?can_strip ~join body] is [body] without the branch to the exit
    block [join] it ends in, the values that branch carries left as the arm's
    trailing statements, when [can_strip] allows removing that branch and the
    result reaches its end: the compiler then puts that branch back. [None] when
    [body] does not end in such a branch, or when the branch has to stay
    written. *)

val targets : string -> Wax_lang.Ast.location Wax_lang.Ast.instr list -> bool
(** [targets name instrs] is whether a branch in [instrs] targets the label
    [name]. *)

val absorb :
  ?can_strip:(Wax_lang.Ast.label -> bool) ->
  join:Wax_lang.Ast.label ->
  typ:Wax_lang.Ast.functype ->
  bodies:Wax_lang.Ast.location Wax_lang.Ast.instr list list ->
  rest:Wax_lang.Ast.location Wax_lang.Ast.instr list ->
  unit ->
  (Wax_lang.Ast.label option
  * Wax_lang.Ast.location Wax_lang.Ast.instr list list)
  option
(** [absorb ~join ~typ ~bodies ~rest] decides whether an exit block [join] of
    type [typ], whose whole content is a [match] or [dispatch] with arms
    [bodies] (all but the last one) and other code [rest] (the last arm, the
    scrutinee or index), becomes that construct's exit block. The arms ending in
    a branch to [join] lose it ({!strip_exit}). It does when the compiler would
    emit the exit block again ({!Wax_lang.Ast_utils.needs_exit_block}): an arm
    then exits, [typ] has results, or another branch still targets [join], which
    then becomes the construct's label. Returns that label and the new arm
    bodies. *)
