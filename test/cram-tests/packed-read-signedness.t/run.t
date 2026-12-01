A packed (i8/i16) array or field read whose signedness is never resolved must
be rejected by the typer, not just by the compiled module's own validation:
WebAssembly has no unsigned-by-default read of a packed value (array.get /
struct.get on one is invalid — only the _s/_u forms exist), so the i32 default
an omitted annotation would give it has no lowering. `wax check` used to
accept these and the conversion then failed its own output validation (a
wax-mutation-fuzzer under-reject finding).

  $ cat > packed.wax <<'WAX'
  > type bytes = [mut i8];
  > type pair = { f: mut i16 };
  > #[export = "a"]
  > fn a(arr: &bytes) -> i32 {
  >     let x = arr[0];
  >     x
  > }
  > #[export = "b"]
  > fn b(r: &pair) {
  >     _ = r.f;
  > }
  > WAX
  $ wax check packed.wax
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  packed.wax:5:13
  3 │ #[export = "a"]
  4 │ fn a(arr: &bytes) -> i32 {
  5 │     let x = arr[0];
    ·             ^^^^^^
  6 │     x
  7 │ }
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error: An 8- or 16-bit read must say whether it is signed.
    ──➤  packed.wax:10:9
   8 │ #[export = "b"]
   9 │ fn b(r: &pair) {
  10 │     _ = r.f;
     ·         ^^^
  11 │ }
  12 │ 
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  [128]

The resolved forms stay accepted, and the annotated form is rejected by the
ordinary type check (a packed read is not an i32 until a signedness says so):

  $ cat > ok.wax <<'WAX'
  > type bytes = [mut i8];
  > #[export = "a"]
  > fn a(arr: &bytes) -> i32 {
  >     let x = arr[0] as i32_u;
  >     x + (arr[1] as i32_s)
  > }
  > WAX
  $ wax check ok.wax

A narrow memory load needs its signedness the same way; it has no unsigned
default. An atomic narrow load only zero-extends, so its hint names that form
alone:

  $ cat > load.wax <<'WAX'
  > memory m: i32 [1, 1] shared;
  > fn f(p: i32) {
  >     let _v = m.load8(p);
  >     _ = m.atomic_load16(p);
  > }
  > WAX
  $ wax check load.wax
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  load.wax:3:14
  1 │ memory m: i32 [1, 1] shared;
  2 │ fn f(p: i32) {
  3 │     let _v = m.load8(p);
    ·              ^^^^^^^^^^
  4 │     _ = m.atomic_load16(p);
  5 │ }
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  load.wax:4:9
  2 │ fn f(p: i32) {
  3 │     let _v = m.load8(p);
  4 │     _ = m.atomic_load16(p);
    ·         ^^^^^^^^^^^^^^^^^^
  5 │ }
  6 │ 
  Hint: An atomic load only zero-extends: write 'as i32_u'.
  [128]

A narrow read reaching a binding through a block, a branch to a label, a hole
or a multi-value binding is rejected as well, at the block whose result type
it would set or at the binding:

  $ cat > shapes.wax <<'WAX'
  > memory m: i32 [1];
  > type bytes = [mut i8];
  > fn f(p: i32, a: &bytes) {
  >     let _v = do { a[0] };
  >     let _w = 'l: do { br 'l m.load16(p); };
  >     m.load8(p);
  >     let _x = _;
  >     let (_y, _z) = (a[0], m.load8(p));
  > }
  > WAX
  $ wax check shapes.wax
  Error:
    This block's value is an 8- or 16-bit read, which must say whether it is
    signed.
   ──➤  shapes.wax:4:14
  2 │ type bytes = [mut i8];
  3 │ fn f(p: i32, a: &bytes) {
  4 │     let _v = do { a[0] };
    ·              ^^^^^^^^^^^
  5 │     let _w = 'l: do { br 'l m.load16(p); };
  6 │     m.load8(p);
  Hint: Cast the read inside the block, for instance with 'as i32_u'.
  Error:
    This block's value is an 8- or 16-bit read, which must say whether it is
    signed.
   ──➤  shapes.wax:5:14
  3 │ fn f(p: i32, a: &bytes) {
  4 │     let _v = do { a[0] };
  5 │     let _w = 'l: do { br 'l m.load16(p); };
    ·              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  6 │     m.load8(p);
  7 │     let _x = _;
  Hint: Cast the read inside the block, for instance with 'as i32_u'.
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  shapes.wax:6:5
  4 │     let _v = do { a[0] };
  5 │     let _w = 'l: do { br 'l m.load16(p); };
  6 │     m.load8(p);
    ·     ^^^^^^^^^^
  7 │     let _x = _;
  8 │     let (_y, _z) = (a[0], m.load8(p));
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error:
    Value 1 of this expression is an 8- or 16-bit read, which must say whether
    it is signed.
    ──➤  shapes.wax:8:20
   6 │     m.load8(p);
   7 │     let _x = _;
   8 │     let (_y, _z) = (a[0], m.load8(p));
     ·                    ^^^^^^^^^^^^^^^^^^
   9 │ }
  10 │ 
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error:
    Value 2 of this expression is an 8- or 16-bit read, which must say whether
    it is signed.
    ──➤  shapes.wax:8:20
   6 │     m.load8(p);
   7 │     let _x = _;
   8 │     let (_y, _z) = (a[0], m.load8(p));
     ·                    ^^^^^^^^^^^^^^^^^^
   9 │ }
  10 │ 
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  [128]

A narrow read left on the stack for a later hole must say whether it is signed
where it is made, too. A signed cast on the hole used to be ignored for a load,
`m.load8(p); _ as i64_s` reading the byte 0xFF as 255, and to crash the
conversion for a packed read:

  $ cat > stack.wax <<'WAX'
  > memory m: i32 [1];
  > type bytes = [mut i8];
  > fn f(p: i32, a: &bytes) -> i64 {
  >     a[0];
  >     _ = _ as i32_s;
  >     m.load8(p);
  >     _ as i64_s
  > }
  > WAX
  $ wax check stack.wax
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  stack.wax:4:5
  2 │ type bytes = [mut i8];
  3 │ fn f(p: i32, a: &bytes) -> i64 {
  4 │     a[0];
    ·     ^^^^
  5 │     _ = _ as i32_s;
  6 │     m.load8(p);
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  stack.wax:6:5
  4 │     a[0];
  5 │     _ = _ as i32_s;
  6 │     m.load8(p);
    ·     ^^^^^^^^^^
  7 │     _ as i64_s
  8 │ }
  Hint: Write 'as i32_s' to sign-extend, or 'as i32_u' to zero-extend.
  [128]

Casting a block does not help, as the block cannot carry the narrow value; the
cast goes on the read inside it, and the block is reported once:

  $ cat > block.wax <<'WAX'
  > memory m: i32 [1];
  > fn f(p: i32) -> i32 { (do { m.load8(p) }) as i32_s }
  > WAX
  $ wax check block.wax
  Error:
    This block's value is an 8- or 16-bit read, which must say whether it is
    signed.
   ──➤  block.wax:2:24
  1 │ memory m: i32 [1];
  2 │ fn f(p: i32) -> i32 { (do { m.load8(p) }) as i32_s }
    ·                        ^^^^^^^^^^^^^^^^^
  3 │ 
  Hint: Cast the read inside the block, for instance with 'as i32_u'.
  [128]

The casts on the reads themselves compile:

  $ cat > ok-stack.wax <<'WAX'
  > memory m: i32 [1];
  > fn f(p: i32) -> i64 {
  >     let _v = do { m.load8(p) as i32_u };
  >     m.load8(p) as i64_s;
  >     _
  > }
  > WAX
  $ wax check ok-stack.wax

A narrow read as a branch of a select, or of an `if` whose result type is
inferred, is reported as missing its cast rather than as branches with no
common type:

  $ cat > branches.wax <<'WAX'
  > memory m: i32 [1, 1] shared;
  > fn f(p: i32, c: i32) {
  >     _ = c ? m.atomic_load8(p) : 1;
  >     _ = if c { m.load8(p) } else { 1 };
  > }
  > WAX
  $ wax check -W eager-select=hidden branches.wax
  Error: An 8- or 16-bit read must say whether it is signed.
   ──➤  branches.wax:3:13
  1 │ memory m: i32 [1, 1] shared;
  2 │ fn f(p: i32, c: i32) {
  3 │     _ = c ? m.atomic_load8(p) : 1;
    ·             ^^^^^^^^^^^^^^^^^
  4 │     _ = if c { m.load8(p) } else { 1 };
  5 │ }
  Hint: An atomic load only zero-extends: write 'as i32_u'.
  Error:
    This block's value is an 8- or 16-bit read, which must say whether it is
    signed.
   ──➤  branches.wax:4:9
  2 │ fn f(p: i32, c: i32) {
  3 │     _ = c ? m.atomic_load8(p) : 1;
  4 │     _ = if c { m.load8(p) } else { 1 };
    ·         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  5 │ }
  6 │ 
  Hint: Cast the read inside the block, for instance with 'as i32_u'.
  [128]
