(module
  (func $f (export "f") (param $x i32) (param $y i32) (param $z i32) (result i32)
    (local $r i32)
    ;; a value && as the condition of an if with no else
    (if (if (result i32) (local.get $x) (then (local.get $y)) (else (i32.const 0)))
      (then (local.set $r (i32.const 1))))
    ;; nested, the inner condition a value &&
    (if (local.get $x)
      (then
        (if (if (result i32) (local.get $y) (then (local.get $z)) (else (i32.const 0)))
          (then (local.set $r (i32.const 2))))))
    ;; the outer label targeted
    (if $o (local.get $x)
      (then
        (if (local.get $y)
          (then (br_if $o (local.get $z)) (local.set $r (i32.const 3))))))
    ;; the inner if with an else
    (if (local.get $x)
      (then
        (if (local.get $y)
          (then (local.set $r (i32.const 4)))
          (else (local.set $r (i32.const 5))))))
    ;; the inner if hinted
    (if (local.get $x)
      (then
        (@metadata.code.branch_hint "\00")
        (if (local.get $y) (then (local.set $r (i32.const 6))))))
    ;; a constant condition
    (if (i32.const 1)
      (then (if (local.get $y) (then (local.set $r (i32.const 7))))))
    (local.get $r)))
