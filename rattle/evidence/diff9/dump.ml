let hex s = let b=Buffer.create 16 in String.iter (fun c->Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s; Buffer.contents b
let rec json = function
  | Message.Null -> "null" | Message.Bool b -> string_of_bool b
  | Message.Int n -> string_of_int n
  | Message.Float f -> Printf.sprintf "%.17g" f
  | Message.String s -> "\"" ^ hex s ^ "\""
  | Message.Array xs -> "[" ^ String.concat "," (List.map json xs) ^ "]"
  | Message.Object xs -> "{" ^ String.concat ","
      (List.map (fun (k,v) -> "\"" ^ hex k ^ "\":" ^ json v) xs) ^ "}"
let () = List.iter (fun (name, desc, schema) ->
  Printf.printf "%s\t%s\t%s\n" (hex name) (hex desc) (json schema)) Tool_wire.overrides
