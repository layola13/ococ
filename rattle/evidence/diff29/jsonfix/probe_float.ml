let show s =
  match float_of_string_opt s with
  | None -> Printf.printf "%S None\n" s
  | Some f -> Printf.printf "%S %Ld %g\n" s (Int64.bits_of_float f) f
let () =
  List.iter show
    [ "1"; " 1"; "\t1"; "\n1"; "\x0b1"; "\x0c1"; "\r1"; " \t\n\x0b\x0c\r1";
      "1 "; "1\t"; "1\n"; "1\x0b"; " +1"; " -1"; "+ 1"; "- 1"; "  inf";
      " -inf"; " nan"; " -nan"; " 0x10"; " _1"; " 1e5"; " .5"; "  ";
      ""; " \x00" ^ "1"; "\xa01"; "1 2"; " + 1"; "\x0b\x0b-2.5e2" ]
