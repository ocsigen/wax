A float-only operator (`/`, `<`, `<=`, `>`, `>=`) applied to integers names
the signed and unsigned forms to write instead, including the compound `/=`:

  $ cat > int-ops.wax <<'WAX'
  > fn f(i: i32, n: i32, l: i64) {
  >     _ = i < n;
  >     _ = l / l;
  >     i /= 2;
  > }
  > WAX
  $ wax check int-ops.wax 2>&1 | grep '^Hint'
  Hint: Integers are compared as signed or unsigned: write '<s' or '<u'.
  Hint: Integer division is signed or unsigned: write '/s' or '/u'.
  Hint: Integer division is signed or unsigned: write '/s=' or '/u='.

No hint when the integer forms would not type-check either, such as operands
of two widths or an integer with a float:

  $ cat > mixed.wax <<'WAX'
  > fn f(i: i32, l: i64, x: f64) {
  >     _ = i < l;
  >     _ = x < i;
  > }
  > WAX
  $ wax check mixed.wax 2>&1 | grep -c '^Hint'
  0
  [1]

An operator suffix glued to the next name, as in `x /scale` (read as
`x /s cale`), is pointed out when putting the letter back gives a name in
scope. The unbound name is the only error reported:

  $ cat > glued.wax <<'WAX'
  > fn f(x: f64, scale: f64, sum: f64) {
  >     _ = x /scale;
  >     _ = x <=sum;
  > }
  > WAX
  $ wax check glued.wax 2>&1 | grep -v '│\|·'
  Error: The variable 'cale' is not bound.
   ──➤  glued.wax:2:13
  Hint:
    To divide by 'scale', put a space after the operator: '/ scale'. Without it,
    '/s' is read as one operator.
  Error: The variable 'um' is not bound.
   ──➤  glued.wax:3:14
  Hint:
    To compare with 'sum', put a space after the operator: '<= sum'. Without it,
    '<=s' is read as one operator.
