An active element segment stores its elements in its table, so its element
type must fit the table's:

  $ cat > mismatch.wax <<'WAX'
  > fn f() {}
  > table t: &func [1] = f;
  > elem e: &?func @ t[0] = [f];
  > WAX
  $ wax check mismatch.wax
  Error:
    This element segment's type '&?func' does not fit the element type '&func'
    of the table it initializes.
   ──➤  mismatch.wax:3:18
  1 │ fn f() {}
  2 │ table t: &func [1] = f;
  3 │ elem e: &?func @ t[0] = [f];
    ·                  ^
  4 │ 
  [128]

A segment whose type is a subtype of the table's is fine:

  $ cat > ok.wax <<'WAX'
  > fn f() {}
  > table t: &?func [1];
  > elem e: &func @ t[0] = [f];
  > WAX
  $ wax check -W unused-field=hidden ok.wax
