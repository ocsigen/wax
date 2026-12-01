An arm of a `match` or `try` that can finish runs on into the next arm. The
warning is given only when the arm certainly finishes, and, for a `try`, when
the next arm takes no payload:

  $ cat > arms.wax <<'WAX'
  > type point = { x: i32 };
  > tag a();
  > tag b();
  > tag n(i32);
  > fn log(x: i32) {}
  > fn work() {}
  > #[export]
  > fn m(v: &?any) -> i32 {
  >     let r: i32 = 5;
  >     match v {
  >         p: &point => { r = p.x; }
  >         _ => { r = 0; }
  >     }
  >     r
  > }
  > #[export]
  > fn t() {
  >     try { work(); } catch {
  >         a => { log(1); }
  >         b => { log(2); }
  >     }
  > }
  > WAX
  $ wax check -W arm-fallthrough=warning arms.wax
  Warning [arm-fallthrough]:
    This arm can finish, and then runs on into the next arm.
    ──➤  arms.wax:11:33
   9 │     let r: i32 = 5;
  10 │     match v {
  11 │         p: &point => { r = p.x; }
     ·                                 ^
  12 │         _ => { r = 0; }
     ·              ^^^^^^^^^^ This next arm then runs too.
  13 │     }
  14 │     r
  Hint:
    To leave the 'match' instead, end the arm with 'return', or put the 'match'
    in a labelled 'do' block and end the arm with a branch to that label.
  Warning [arm-fallthrough]:
    This arm can finish, and then runs on into the next arm.
    ──➤  arms.wax:19:24
  17 │ fn t() {
  18 │     try { work(); } catch {
  19 │         a => { log(1); }
     ·                        ^
  20 │         b => { log(2); }
     ·              ^^^^^^^^^^^ This next arm then runs too.
  21 │     }
  22 │ }
  Hint:
    To leave the 'try' instead, end the arm with 'return', or give the 'try' a
    label and end the arm with a branch to it.

Not reported: arms that leave the construct (including an `if` that returns on
both sides), an empty arm sharing the next arm's body, an arm whose end is not
certain (a `loop`), and a `try` arm passing a payload on to the next one:

  $ cat > quiet.wax <<'WAX'
  > type point = { x: i32 };
  > tag a();
  > tag b();
  > tag n(i32);
  > fn work() {}
  > #[export]
  > fn m1(v: &?any, c: i32) -> i32 {
  >     match v {
  >         p: &point => { return p.x; }
  >         null => { if c { return 1; } else { return 2; } }
  >         _ => { return 0; }
  >     }
  > }
  > #[export]
  > fn m2(v: &?any) -> i32 {
  >     match v {
  >         null => { }
  >         _ => { return 0; }
  >     }
  > }
  > #[export]
  > fn m3(v: &?any) -> i32 {
  >     match v {
  >         null => { 'l: loop { br 'l; } }
  >         _ => { return 0; }
  >     }
  > }
  > #[export]
  > fn t() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         a => { 7; }
  >         n => { _ + 1; }
  >     }
  > }
  > WAX
  $ wax check -W arm-fallthrough=warning quiet.wax

When the next arm takes a value, an arm that finishes without leaving one, or
leaving one of the wrong type, is an error. The error says that the arm runs
on into the next one, and what that arm takes:

  $ cat > errors.wax <<'WAX'
  > type point = { x: i32 };
  > type pair = { a: i32, b: i32 };
  > tag a();
  > tag b();
  > tag n(i32);
  > fn work() {}
  > fn log(x: i32) {}
  > fn m1(v: &?any) -> i32 {
  >     match v {
  >         null => { log(1); }
  >         p: &point => { return p.x; }
  >         _ => { return 0; }
  >     }
  > }
  > fn m2(v: &?any) -> i32 {
  >     match v {
  >         p: &point => { 5; }
  >         q: &pair => { return q.a; }
  >         _ => { return 0; }
  >     }
  > }
  > fn t1() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         a => { 1; }
  >         b => { 2; }
  >     }
  > }
  > fn t2() -> i32 {
  >     try i32 { work(); 0 } catch {
  >         a => { log(1); }
  >         n => { _ + 1; }
  >     }
  > }
  > WAX
  $ wax check errors.wax 2>&1 | grep -A2 '^Error'
  Error:
    This arm can finish, and then runs on into the next arm, which takes a value
    that this arm does not leave.
  --
  Error:
    This arm can finish with this value, of type 'number', and then runs on into
    the next arm, which takes '&pair'.
  --
  Error:
    This arm can finish with this value, and then runs on into the next arm,
    which takes nothing.
  --
  Error:
    This arm can finish, and then runs on into the next arm, which takes a value
    that this arm does not leave.
