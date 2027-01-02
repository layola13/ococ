let () =
  List.iter (fun s -> Printf.printf "%s -> %s\n" s
    (match int_of_string_opt s with None -> "None" | Some i -> string_of_int i))
    ["0x1_2"; "0x_12"; "0x12_"; "0x+12"; "0x-1"; "1_000"; "+5"; "0b101"];
  List.iter (fun s ->
    let body = "data: {\"type\":\"\\u" ^ s ^ "esponse.completed\"}\n\ndata: after\n\n" in
    Printf.printf "u%s -> %d payloads\n" s
      (List.length (Stream.parse_all body)))
    ["0072"; "0_72"; "_072"; "+072"; "zzzz"; "007"];
  (* float_of_string_opt token shapes via terminal-adjacent parse: use sse_events? just print *)
  List.iter (fun s -> Printf.printf "f %s -> %s\n" s
    (match float_of_string_opt s with None -> "None" | Some f -> string_of_float f))
    ["1."; "1e"; "1e+"; "--1"; "1-2"; "1+2"; "inf"; "1_0.5"]
