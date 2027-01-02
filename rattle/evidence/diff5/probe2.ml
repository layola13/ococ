let show s =
  match Message_json.json_of_string s with
  | Ok v -> Printf.printf "%S ok %s\n" s (Message_json.json_to_string v)
  | Error e -> Printf.printf "%S err %s\n" s e
let () =
  List.iter show
    [ {|"\u1_23"|}; {|"\u_123"|}; {|"\u123_"|}; {|"\u+123"|}; {|"\u 123"|};
      "1.e5"; "+.5"; "-.5e-2"; "+.e5"; "1e+"; "0e999"; "1e-999"; "-1e-999";
      "9007199254740993"; "4611686018427387903"; "-4611686018427387904";
      "-4611686018427387905"; "++1"; "+-1"; "-+1"; "1..2"; "1.2.3"; "e"; "E5";
      ".e5"; "1ee5"; "0.30000000000000004" ]
