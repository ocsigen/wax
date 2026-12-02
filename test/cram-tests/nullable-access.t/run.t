A field or array access through a nullable reference traps if the reference is
null. The `nullable-access` warning reports it, and is hidden by default:

  $ wax check access.wax

  $ wax check -W nullable-access=warning access.wax
  Warning [nullable-access]: This access traps if the reference is null.
   ──➤  access.wax:3:47
  1 │ type point = { x: mut i32 };
  2 │ type bytes = [mut i8];
  3 │ #[export = "get"] fn get(p: &?point) -> i32 { p.x }
    ·                                               ^^^
  4 │ #[export = "set"] fn set(p: &?point) { p.x = 1; }
  5 │ #[export = "item"] fn item(a: &?bytes) -> i32 { a[0] as i32_u }
  Hint:
    Write 'r!' to make the check explicit, or get a non-nullable reference
    first, with a 'match' or 'br_on_null'.
  Warning [nullable-access]: This access traps if the reference is null.
   ──➤  access.wax:4:40
  2 │ type bytes = [mut i8];
  3 │ #[export = "get"] fn get(p: &?point) -> i32 { p.x }
  4 │ #[export = "set"] fn set(p: &?point) { p.x = 1; }
    ·                                        ^^^^^^^
  5 │ #[export = "item"] fn item(a: &?bytes) -> i32 { a[0] as i32_u }
  6 │ #[export = "len"] fn len(a: &?array) -> i32 { a.length() }
  Hint:
    Write 'r!' to make the check explicit, or get a non-nullable reference
    first, with a 'match' or 'br_on_null'.
  Warning [nullable-access]: This access traps if the reference is null.
   ──➤  access.wax:5:49
  3 │ #[export = "get"] fn get(p: &?point) -> i32 { p.x }
  4 │ #[export = "set"] fn set(p: &?point) { p.x = 1; }
  5 │ #[export = "item"] fn item(a: &?bytes) -> i32 { a[0] as i32_u }
    ·                                                 ^^^^
  6 │ #[export = "len"] fn len(a: &?array) -> i32 { a.length() }
  7 │ #[export = "copy"] fn copy(a: &bytes, b: &?bytes) { a.copy(0, b, 0, 1); }
  Hint:
    Write 'r!' to make the check explicit, or get a non-nullable reference
    first, with a 'match' or 'br_on_null'.
  Warning [nullable-access]: This access traps if the reference is null.
   ──➤  access.wax:6:47
  4 │ #[export = "set"] fn set(p: &?point) { p.x = 1; }
  5 │ #[export = "item"] fn item(a: &?bytes) -> i32 { a[0] as i32_u }
  6 │ #[export = "len"] fn len(a: &?array) -> i32 { a.length() }
    ·                                               ^^^^^^^^^^
  7 │ #[export = "copy"] fn copy(a: &bytes, b: &?bytes) { a.copy(0, b, 0, 1); }
  8 │ 
  Hint:
    Write 'r!' to make the check explicit, or get a non-nullable reference
    first, with a 'match' or 'br_on_null'.
  Warning [nullable-access]: This access traps if the reference is null.
   ──➤  access.wax:7:53
  5 │ #[export = "item"] fn item(a: &?bytes) -> i32 { a[0] as i32_u }
  6 │ #[export = "len"] fn len(a: &?array) -> i32 { a.length() }
  7 │ #[export = "copy"] fn copy(a: &bytes, b: &?bytes) { a.copy(0, b, 0, 1); }
    ·                                                     ^^^^^^^^^^^^^^^^^^
  8 │ 
  Hint:
    Write 'r!' to make the check explicit, or get a non-nullable reference
    first, with a 'match' or 'br_on_null'.

The WebAssembly form reports the same instructions:

  $ wax -f wat access.wax -o access.wat
  $ wax check -W nullable-access=warning access.wat 2>&1 | grep -c 'nullable-access'
  5

A non-nullable reference, an explicit `!`, or the binding of a `match` arm is
not reported:

  $ wax check -W nullable-access=warning quiet.wax
