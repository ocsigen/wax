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
