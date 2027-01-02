(* Slice 29 differential: json float_of_string_opt leading
   C isspace fix (oracle stdlib parser skips space/\t/\n/
   \x0b/\x0c/\r before the sign; trailing whitespace and
   sign-digit gaps rejected), via Json.as_float/equal on
   directly constructed Number raws, plus generation
   duration_of_string VT cases after wrapper removal. *)
let slice29_jsonfix_run () =
  let show label = function
    | None -> Printf.printf "%s None\n" label
    | Some f -> Printf.printf "%s %Ld\n" label (Int64.bits_of_float f)
  in
  let cases =
    [ "1"; " 1"; "\t1"; "\n1"; "\x0b1"; "\x0c1"; "\r1";
      " \t\n\x0b\x0c\r1"; "1 "; "1\t"; "1\n"; "1\x0b"; "1\x0c";
      "1\r"; " +1"; " -1"; "+ 1"; "- 1"; "  inf"; " -inf";
      " +infinity"; " nan"; " -nan"; " 0x10"; " -0x1.8p1";
      " _1"; " 1e5"; " .5"; "  "; ""; " \x00" ^ "1"; "\xa01";
      "1 2"; " + 1"; "\x0b\x0b-2.5e2"; "\x0b+0"; " -0" ]
  in
  List.iteri
    (fun i s ->
      show (Printf.sprintf "f%d" i) (float_of_string_opt s);
      show (Printf.sprintf "a%d" i) (Json.as_float (Json.Number s)))
    cases;
  Printf.printf "eq1 %b\n" (Json.equal (Json.Number " 1") (Json.Number "1.0"));
  Printf.printf "eq2 %b\n" (Json.equal (Json.Number "\x0b2") (Json.Number "2"));
  Printf.printf "eq3 %b\n" (Json.equal (Json.Number "1 ") (Json.Number "1"));
  List.iteri
    (fun i s ->
      show (Printf.sprintf "d%d" i) (Generation.duration_of_string s))
    [ "\x0b5"; "\x0b5 seconds"; "5 seconds"; "\x0b-2 minutes";
      " \x0b5 seconds"; "\x0b\x0b1.5 hours" ]
