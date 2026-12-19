(* Float + Int64/Int32 arithmetic and printing.
   Exercises float ops, sqrt/floor/ceil, Printf %f %.2f %e %g,
   Int64 mul/div/rem/shift/to_string, int_of_float/float_of_int,
   Array float fold (numerical integration). *)
let () =
  let pi = 4.0 *. atan 1.0 in
  Printf.printf "pi=%.10f\n" pi;
  Printf.printf "%f %.2f %e %g\n" 1234.5678 1234.5678 1234.5678 0.00001234;
  Printf.printf "sqrt2=%.6f floor=%.1f ceil=%.1f\n" (sqrt 2.0)
    (floor 3.7) (ceil 3.2);
  let n = 1000 in
  let h = 1.0 /. float_of_int n in
  let sum = ref 0.0 in
  for i = 0 to n - 1 do
    let x = (float_of_int i +. 0.5) *. h in
    sum := !sum +. (4.0 /. (1.0 +. x *. x))
  done;
  Printf.printf "integral pi=%.6f\n" (!sum *. h);
  let a = Int64.mul 123456789L 987654321L in
  Printf.printf "i64 mul=%s div=%s rem=%s\n" (Int64.to_string a)
    (Int64.to_string (Int64.div a 1000000L))
    (Int64.to_string (Int64.rem a 1000000L));
  Printf.printf "i64 shift=%s neg=%s\n"
    (Int64.to_string (Int64.shift_left 1L 40))
    (Int64.to_string (Int64.neg a));
  let b = Int32.add 2000000000l 200000000l in
  Printf.printf "i32 wrap=%s\n" (Int32.to_string b);
  Printf.printf "int_of_float=%d float_of_int=%.1f\n" (int_of_float 9.99)
    (float_of_int 7)
