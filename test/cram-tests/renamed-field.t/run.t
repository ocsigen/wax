A WebAssembly struct subtype may name an inherited field differently from its
supertype, but in Wax a field has one name in all the subtypes of a type.
Converting to Wax gives an inherited field the name its supertype gives it,
and a field of the subtype's own whose name then clashes is renamed (here
`f_2`), so every access names its field directly.

  $ wax -f wax renamed.wat | tee renamed.wax
  type s1 = open { f: mut i32 };
  type s2: s1 = open { .., f_2: i32 };
  type s3: s2 = { .. };
  #[export]
  fn get(x: &s2) -> i32 {
      x.f;
  }
  #[export]
  fn set(x: &s2) {
      x.f = 1;
  }
  #[export]
  fn get3(x: &s3) -> i32 {
      x.f_2 + x.f;
  }

Converting back reads the same fields, each through the receiver's own type.

  $ wax -f wat renamed.wax
  (type $s1 (sub (struct (field $f (mut i32)))))
  (type $s2 (sub $s1 (struct (field $f (mut i32)) (field $f_2 i32))))
  (type $s3 (sub final $s2 (struct (field $f (mut i32)) (field $f_2 i32))))
  (func $get (export "get") (param $x (ref $s2)) (result i32)
    (struct.get $s2 $f (local.get $x))
  )
  (func $set (export "set") (param $x (ref $s2))
    (struct.set $s2 $f (local.get $x) (i32.const 1))
  )
  (func $get3 (export "get3") (param $x (ref $s3)) (result i32)
    (i32.add (struct.get $s3 $f_2 (local.get $x))
      (struct.get $s3 $f (local.get $x)))
  )

The renaming is reported as a naming notice, hidden by default:

  $ wax -f wax -W naming-conflict=warning renamed.wat 2>&1 >/dev/null | grep -A1 'naming-conflict'
  Warning [naming-conflict]:
    This field is named 'f' by a supertype; renaming it from 'a', as a field
  --
  Warning [naming-conflict]:
    The name 'f' is already in use; renaming this occurrence to 'f_2'.
  --
  Warning [naming-conflict]:
    This field is named 'f' by a supertype; renaming it from 'b', as a field
  --
  Warning [naming-conflict]:
    This field is named 'f_2' by a supertype; renaming it from 'c', as a field
