(module
  (func $right (export "right") (param $x i32) (result i32)
    (i32.xor (local.get $x) (i32.const -1)))
  (func $hex (export "hex") (param $x i64) (result i64)
    (i64.xor (local.get $x) (i64.const 0xffff_ffff_ffff_ffff)))
  (func $left (export "left") (param $x i32) (result i32)
    (i32.xor (i32.const -1) (local.get $x)))
  (func $low (export "low") (param $x i64) (result i64)
    (i64.xor (local.get $x) (i64.const 0xffffffff)))
  (func $dead (export "dead") (result i32)
    unreachable
    i64.const -1
    i64.xor
    i64.eqz))
