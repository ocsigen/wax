(* Exercises the Wax editor features ([Wax_editor.*]) around conditional
   compilation. Each section drives one feature against a small module and prints
   a compact summary checked against the golden output.

   The focus is definitions that appear once per [#[if]]/[#[else]] branch: a
   name defined in both branches, with a single use shared outside the
   conditional. Renaming from that shared use, or from *either* branch's
   definition, must reach every definition and the use — otherwise the module
   would break under the configuration whose branch was left unrenamed. The
   outline must likewise list a conditional-guarded definition, not skip it. *)

let src =
  "#[if(debug)]\n\
   {\n\
  \    fn f() -> i32 { 1 }\n\
   }\n\
   #[else]\n\
   {\n\
  \    fn f() -> i32 { 2 }\n\
   }\n\n\
   fn g() -> i32 { f() }\n"

(* Locate the [nth] (0-based) occurrence of [sub] in [src] as a 0-based (line,
   column) plus an in-token [off], so probes need no hand-counted columns. *)
let find sub nth off =
  let rec loop from n =
    let i = Str.search_forward (Str.regexp_string sub) src from in
    if n = 0 then i else loop (i + 1) (n - 1)
  in
  let i = loop 0 nth in
  let line = ref 0 and bol = ref 0 in
  String.iteri
    (fun j c ->
      if j < i && c = '\n' then (
        incr line;
        bol := j + 1))
    src;
  (!line, i - !bol + off)

let show_loc (loc : Wax_utils.Ast.location) =
  Printf.sprintf "(%d,%d)-(%d,%d)" loc.loc_start.pos_lnum
    (loc.loc_start.pos_cnum - loc.loc_start.pos_bol)
    loc.loc_end.pos_lnum
    (loc.loc_end.pos_cnum - loc.loc_end.pos_bol)

let show_rename outcome =
  match outcome with
  | Editor_common.Rename_edits edits ->
      List.iter
        (fun (loc, repl) -> Printf.printf "  %s := %s\n" (show_loc loc) repl)
        edits
  | Editor_common.Rename_conflict message ->
      Printf.printf "  conflict: %s\n" message

let refs label l c =
  Printf.printf "%s:\n" label;
  List.iter
    (fun loc -> Printf.printf "  %s\n" (show_loc loc))
    (Wax_editor.references_string src l c)

let () =
  (* The [f] of the first ([#[if]]) definition, the [f] of the second ([#[else]])
     definition, and the [f] of the call [f()] outside the conditional. *)
  let if_l, if_c = find "fn f" 0 3 in
  let else_l, else_c = find "fn f" 1 3 in
  let use_l, use_c = find "f()" 0 0 in

  (* References from each occurrence must return the same three spans: both
     definitions and the use. *)
  refs "=== references (from #[if] definition)" if_l if_c;
  refs "=== references (from #[else] definition)" else_l else_c;
  refs "=== references (from the shared use)" use_l use_c;
  print_newline ();

  (* Rename from the #[if] definition (the regression: it used to rename only
     that branch's definition + the use, leaving the #[else] definition stale). *)
  Printf.printf "=== rename f -> h (from #[if] definition) ===\n";
  show_rename (Wax_editor.rename_string src if_l if_c "h");
  Printf.printf "=== rename f -> h (from #[else] definition) ===\n";
  show_rename (Wax_editor.rename_string src else_l else_c "h");
  print_newline ();

  (* The outline must list both branches' [f] and the top-level [g], descending
     into the conditional rather than dropping the guarded definitions. *)
  Printf.printf "=== symbols (outline) ===\n";
  List.iter
    (fun (s : Editor_common.sym) ->
      Printf.printf "  %s %s %s\n" s.s_kind s.s_name (show_loc s.s_selection))
    (Wax_editor.symbols_string src);
  print_newline ();

  (* Contextual type completion. Each case is its own buffer with the cursor at
     the end of [sub]. A value-type position (after [let x:]) offers the numeric
     value-type keywords among the general candidates; a heap-type position
     (right after [&]) short-circuits to just the abstract heap types plus the
     module's named types — numeric value types must NOT appear there. *)
  let complete ?(only = fun _ -> true) label csrc sub =
    let i = Str.search_forward (Str.regexp_string sub) csrc 0 in
    let line = ref 0 and bol = ref 0 in
    String.iteri
      (fun j c ->
        if j < i && c = '\n' then (
          incr line;
          bol := j + 1))
      csrc;
    let col = i - !bol + String.length sub in
    Printf.printf "%s:\n" label;
    Wax_editor.completion_string csrc !line col []
    |> List.filter only
    |> List.map (fun (c : Editor_common.completion) ->
        Printf.sprintf "%s:%s" c.k_name c.k_kind)
    |> List.sort compare
    |> List.iter (fun s -> Printf.printf "  %s\n" s)
  in
  complete "=== completion (value-type position, value types only) ==="
    ~only:(fun (c : Editor_common.completion) -> c.k_detail = "value type")
    "type Node = { next: i32 }\nfn f() -> i32 { let x: i32 = 0; x }\n" "let x: ";
  complete "=== completion (heap-type position, after &) ==="
    "type Node = { next: i32 }\nfn f() -> i32 { let x: &i32 = 0; 0 }\n"
    "let x: &";
  (* Binary bitwise-AND: [&] here follows the operand [x], so it must NOT be
     read as a reference type — ordinary completion (locals/keywords/module
     names), with the heap types [any]/[func] absent. *)
  complete "=== completion (binary-AND position, no heap types) ==="
    ~only:(fun (c : Editor_common.completion) ->
      c.k_name = "any" || c.k_name = "func" || c.k_name = "x" || c.k_name = "g")
    "fn g() -> i32 { let x = 5; let y = x & 0; y }\n" "x & ";
  print_newline ();

  (* A field access whose field is at another position in another
     configuration (a type defined differently in each branch) is fine in
     each: [wax check] accepts it, and the editor reports what [wax check]
     does. *)
  Printf.printf "=== diagnostics (configuration-dependent field position) ===\n";
  let diags =
    Wax_editor.check_string
      "#[if(p)] { type t = { f: i32 }; fn make() -> &t { return {t| f: 1}; } }\n\
       #[else] { type t = { a: i32, f: i32 };\n\
       fn make() -> &t { return {t| a: 1, f: 2}; } }\n\
       #[export] fn get() -> i32 { return make().f; }\n"
  in
  List.iter
    (fun (d : Editor_common.diag) ->
      Printf.printf "  %s %s\n" (show_loc d.location) d.message)
    diags;
  Printf.printf "  (%d diagnostics)\n" (List.length diags);
  print_newline ();

  (* A function defined in each branch with a different signature is one
     completion candidate, listing both. *)
  Printf.printf "=== completion (function defined in each branch) ===\n";
  let fsrc =
    "#[if(p)] { fn h() -> i64 { 0 } } #[else] { fn h() -> i32 { 0 } }\n\
     fn g() { _ = h(); }\n"
  in
  Wax_editor.completion_string fsrc 1 13 []
  |> List.iter (fun (c : Editor_common.completion) ->
      if c.k_name = "h" then
        Printf.printf "  %s:%s %s\n" c.k_name c.k_kind c.k_detail);
  print_newline ();

  (* A cast to a type alias that stands for a different type in each branch is
     fine in each configuration: [wax check] accepts it, and only converting
     the module as one for every configuration rejects it. The editor reports
     what [wax check] does. *)
  Printf.printf "=== diagnostics (cast to a conditional alias) ===\n";
  let diags =
    Wax_editor.check_string
      "#[if(p)] { type n = &?eq; } #[else] { type n = &?any; }\n\
       #[export] fn c(x: &?any) -> n { return x as n; }\n"
  in
  List.iter
    (fun (d : Editor_common.diag) ->
      Printf.printf "  %s %s\n" (show_loc d.location) d.message)
    diags;
  Printf.printf "  (%d diagnostics)\n" (List.length diags);
  print_newline ();

  (* A type alias defined in each branch: a hover on a use shows each
     definition, and its completion candidate lists both types. *)
  let asrc =
    "#[if(p)] { type n = i64; } #[else] { type n = i32; }\n\
     fn f(x: n) -> n { x }\n"
  in
  Printf.printf "=== hover (use of a conditional type alias) ===\n";
  (match Wax_editor.hover_string asrc 1 8 with
  | Some h ->
      Printf.printf "  %s\n"
        (String.concat "\n  " (String.split_on_char '\n' h.h_type))
  | None -> Printf.printf "  (none)\n");
  complete "=== completion (conditional type alias) ==="
    ~only:(fun (c : Editor_common.completion) -> c.k_name = "n")
    asrc "fn f(x: ";
  Wax_editor.completion_string asrc 1 8 []
  |> List.iter (fun (c : Editor_common.completion) ->
      if c.k_name = "n" then Printf.printf "  detail: %s\n" c.k_detail);
  (* The outline lists each definition, and every occurrence of the alias is
     highlighted as a type. *)
  Printf.printf "=== symbols (conditional type alias) ===\n";
  List.iter
    (fun (s : Editor_common.sym) ->
      Printf.printf "  %s %s %s\n" s.s_kind s.s_name (show_loc s.s_selection))
    (Wax_editor.symbols_string asrc);
  Printf.printf "=== semantic tokens (conditional type alias) ===\n";
  List.iter
    (fun (t : Editor_common.sem_token) ->
      Printf.printf "  (%d,%d)+%d %s\n" t.st_line t.st_char t.st_len t.st_type)
    (Wax_editor.semantic_tokens_string asrc);
  print_newline ();

  (* A constant used as a key of a keyed [dispatch] bracket is a use of the
     global: references and rename reach it from the definition, and it is
     hovered and highlighted like any other use. *)
  let ksrc =
    "const TAG = 1;\n\
     #[export] fn f(x: i32) { dispatch x [TAG -> 'a, else 'b] { 'a: {} 'b: {} \
     } }\n"
  in
  let key_c = Str.search_forward (Str.regexp_string "TAG ->") ksrc 0 in
  let key_c = key_c - (String.index ksrc '\n' + 1) in
  Printf.printf "=== references (global used as a dispatch key) ===\n";
  List.iter
    (fun loc -> Printf.printf "  %s\n" (show_loc loc))
    (Wax_editor.references_string ksrc 0 6);
  Printf.printf "=== rename TAG -> KIND (from the dispatch key) ===\n";
  show_rename (Wax_editor.rename_string ksrc 1 key_c "KIND");
  Printf.printf "=== hover (dispatch key) ===\n";
  (match Wax_editor.hover_string ksrc 1 key_c with
  | Some h -> Printf.printf "  %s\n" h.h_type
  | None -> Printf.printf "  (none)\n");
  Printf.printf "=== semantic tokens (dispatch key) ===\n";
  List.iter
    (fun (t : Editor_common.sem_token) ->
      if t.st_line = 1 && t.st_char = key_c then
        Printf.printf "  (%d,%d)+%d %s\n" t.st_line t.st_char t.st_len t.st_type)
    (Wax_editor.semantic_tokens_string ksrc)
