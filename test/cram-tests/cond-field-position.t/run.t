A field access outside a conditional annotation is converted once for every
configuration, from the struct type its value has in one of them. A field
cannot move within a type hierarchy, as a subtype keeps its supertype's field
names: moved.wax, where s2 would put s1's field f at another position, is
rejected where s2 is defined.

  $ wax check moved.wax
  Error:
    This field is the field 'f' of 's1', so it must keep that name: a field has
    one name in all the subtypes of a type.
   ──➤  moved.wax:2:17
  1 │ type s1 = open { f: i32 };
    ·                  ^ The supertype names it here.
  2 │ type s2: s1 = { a: i32, f: i32 };
    ·                 ^
  3 │ #[if(p)]
  4 │ {
  Hint: Name it 'f', or write '..' to inherit the supertype's fields.
  [128]

A type defined differently in each branch is fine: the access names the field,
which each configuration finds at its own position.

  $ wax -f wat per-branch.wax
  (@if $p
    (@then
      (type $t (struct (field $f i32)))
      (func $make (result (ref $t)) (return (struct.new $t (i32.const 1)))))
    (@else
      (type $t (struct (field $a i32) (field $f i32)))
      (func $make (result (ref $t))
        (return (struct.new $t (i32.const 1) (i32.const 2)))))
  )
  (func $get (export "get") (result i32)
    (return (struct.get $t $f (call $make)))
  )

Where the field is at the same position in every configuration, the access
converts.

  $ wax check same.wax
  $ wax -f wat same.wax
  (type $s1 (sub (struct (field $f i32))))
  (type $s2 (sub final $s1 (struct (field $f i32) (field $g i32))))
  (@if $p
    (@then
      (func $make (result (ref $s1)) (return (struct.new $s1 (i32.const 1)))))
    (@else
      (func $make (result (ref $s2))
        (return (struct.new $s2 (i32.const 1) (i32.const 2)))))
  )
  (func $get (export "get") (result i32)
    (return (struct.get $s1 $f (call $make)))
  )

It names the type the others are subtypes of, whichever branch defines it.

  $ wax -f wat same-swapped.wax
  (type $s1 (sub (struct (field $f i32))))
  (type $s2 (sub final $s1 (struct (field $f i32) (field $g i32))))
  (@if $p
    (@then
      (func $make (result (ref $s2))
        (return (struct.new $s2 (i32.const 1) (i32.const 2)))))
    (@else
      (func $make (result (ref $s1)) (return (struct.new $s1 (i32.const 1)))))
  )
  (func $get (export "get") (result i32)
    (return (struct.get $s1 $f (call $make)))
  )
