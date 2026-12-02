A condition `a & b` that combines a test (0 or 1) with a value that can be any
number only looks at that value's lowest bit:

  $ cat > cond.wax <<'WAX'
  > #[export]
  > fn f(a: i32, b: i32, y: i32) -> i32 {
  >     if (a <s b) & y { return 1; }
  >     0
  > }
  > WAX
  $ wax check -W bitwise-condition=warning cond.wax
  Warning [bitwise-condition]:
    This '&' combines a test, which is 0 or 1, with a value that can be any
    number, so only the lowest bit of that value counts.
   ──➤  cond.wax:3:17
  1 │ #[export]
  2 │ fn f(a: i32, b: i32, y: i32) -> i32 {
  3 │     if (a <s b) & y { return 1; }
    ·                 ^
    ·                   ^ This value can be any number.
  4 │     0
  5 │ }
  Hint:
    Compare the value with 0, so that both sides are tests: '(y != 0)'. Or write
    '&&', which takes any non-zero value as true, and evaluates its right side
    only when the left side is true.

Not reported: two tests, a constant mask, two plain values (which may be a
mask test), and `|`:

  $ cat > quiet.wax <<'WAX'
  > #[export]
  > fn f(a: i32, b: i32, x: i32, y: i32, flags: i32, mask: i32) -> i32 {
  >     if (a <s b) & (y != 0) { return 1; }
  >     if flags & 4 { return 2; }
  >     if flags & mask { return 3; }
  >     if x | (a <s b) { return 4; }
  >     0
  > }
  > WAX
  $ wax check -W bitwise-condition=warning quiet.wax
