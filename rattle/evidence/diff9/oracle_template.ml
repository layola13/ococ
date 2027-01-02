(* Differential oracle driver, slice 9. Generated body from
   gen_drivers.py case table; helpers + scripted scenarios
   here. Stubs: message/pty/session/global_paths/sqlite_store. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b
let show_opt = function None -> "-" | Some s -> hex s
let show_json_opt = function None -> "-" | Some j -> hex (Json.to_string j)
let show_log db =
  List.iter (fun l -> Printf.printf "log %s\n" (hex l)) db.Sqlite_store.log
let show_pty i text =
  match Json.parse text with
  | Error _ -> Printf.printf "pty %d parseerr\n" i
  | Ok j -> (match Pty_info.decode j with
      | Ok info -> Printf.printf "pty %d ok %s %s %s %s %s %s %d %s\n" i
          (hex info.Pty.id) (hex info.Pty.title) (hex info.Pty.command)
          (String.concat "," (List.map hex info.Pty.args)) (hex info.Pty.cwd)
          (hex info.Pty.status) info.Pty.pid
          (match info.Pty.exit_code with Some n -> string_of_int n | None -> "-")
      | Error e -> Printf.printf "pty %d err %s\n" i (hex e))
let show_att i a =
  Printf.printf "att %d %s %s %s %Ld %b\n" i
    (match a.Session_view.idle with Some n -> Int64.to_string n | None -> "-")
    (match a.Session_view.viewed with Some n -> Int64.to_string n | None -> "-")
    (show_opt a.Session_view.outcome) a.Session_view.updated (Session_view.unread a)
let show_sess i s =
  Printf.printf "sess %d %s %s %s %Ld\n" i
    (match s.Session.time_idle with Some n -> Int64.to_string n | None -> "-")
    (match s.Session.time_viewed with Some n -> Int64.to_string n | None -> "-")
    (show_opt s.Session.outcome) s.Session.time_updated
(* Message_json.json_to_string replica for tool schemas *)
let msg_escape buffer s =
  Buffer.add_char buffer '"';
  String.iter (fun c -> match c with
    | '"' -> Buffer.add_string buffer "\\\""
    | '\\' -> Buffer.add_string buffer "\\\\"
    | '\n' -> Buffer.add_string buffer "\\n"
    | '\r' -> Buffer.add_string buffer "\\r"
    | '\t' -> Buffer.add_string buffer "\\t"
    | '\b' -> Buffer.add_string buffer "\\b"
    | '\012' -> Buffer.add_string buffer "\\f"
    | c when Char.code c < 0x20 ->
        Buffer.add_string buffer (Printf.sprintf "\\u%04x" (Char.code c))
    | c -> Buffer.add_char buffer c) s;
  Buffer.add_char buffer '"'
let rec msg_write buffer = function
  | Message.Null -> Buffer.add_string buffer "null"
  | Message.Bool b -> Buffer.add_string buffer (if b then "true" else "false")
  | Message.Int n -> Buffer.add_string buffer (string_of_int n)
  | Message.Float f ->
      if Float.is_integer f && Float.abs f < 1e15 then
        Buffer.add_string buffer (Printf.sprintf "%.1f" f)
      else Buffer.add_string buffer (Printf.sprintf "%.17g" f)
  | Message.String s -> msg_escape buffer s
  | Message.Array xs ->
      Buffer.add_char buffer '[';
      List.iteri (fun i x -> if i > 0 then Buffer.add_char buffer ','; msg_write buffer x) xs;
      Buffer.add_char buffer ']'
  | Message.Object xs ->
      Buffer.add_char buffer '{';
      List.iteri (fun i (k, v) ->
        if i > 0 then Buffer.add_char buffer ',';
        msg_escape buffer k; Buffer.add_char buffer ':'; msg_write buffer v) xs;
      Buffer.add_char buffer '}'
let msg_json_to_string v =
  let b = Buffer.create 256 in msg_write b v; Buffer.contents b
let show_entries entries =
  String.concat ";" (List.map (fun e -> hex e.Kv.key ^ "=" ^ hex (Json.to_string e.Kv.value)) entries)
let show_scan i r =
  Printf.printf "scan %d %s next=%s\n" i (show_entries r.Kv.entries) (show_opt r.Kv.next)
let show_models ms =
  String.concat "," (List.map (fun m -> hex (Model_preference.key m)) ms)
let show_pref i p =
  Printf.printf "pref %d recent=%s favorite=%s variant=%s encode=%s pretty=%s\n" i
    (show_models p.Model_preference.recent) (show_models p.Model_preference.favorite)
    (String.concat "," (List.map (fun (k, v) -> hex k ^ "=" ^ hex v) p.Model_preference.variant))
    (hex (Json.to_string (Model_preference.encode p)))
    (hex (Json.to_string_pretty (Model_preference.encode p)))

let () =
@@BODY@@
  ()
