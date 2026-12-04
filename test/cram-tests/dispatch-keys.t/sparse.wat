(module
  (func (export "sparse") (param $x i32) (result i32)
    (block $d
      (block $b
        (block $a (br_table $a $d $d $d $b $d $d $b $d (local.get $x)))
        (return (i32.const 1)))
      (return (i32.const 2)))
    (i32.const 3))
  (func (export "trailing") (param $x i32) (result i32)
    (block $d
      (block $a (br_table $a $d $d $d $d (local.get $x)))
      (return (i32.const 1)))
    (i32.const 3))
  (func (export "dense") (param $x i32) (result i32)
    (block $d
      (block $b
        (block $a (br_table $a $d $b $d (local.get $x)))
        (return (i32.const 1)))
      (return (i32.const 2)))
    (i32.const 3))
  (func (export "value") (param $x i32) (result i32)
    (block $d (result i32)
      (block $a (result i32)
        (br_table $a $d $d $d $a $d (i32.const 7) (local.get $x)))
      (drop)
      (i32.const 1))))
