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
  let a = App.make ?name:None ?version:None ?channel:None () in
  Printf.printf "app 0 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:(Some "x") ?version:None ?channel:None () in
  Printf.printf "app 1 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:None ?version:(Some "2.5") ?channel:None () in
  Printf.printf "app 2 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:None ?version:None ?channel:(Some "stable") () in
  Printf.printf "app 3 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:(Some "") ?version:(Some "") ?channel:(Some "") () in
  Printf.printf "app 4 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:(Some "a/b") ?version:(Some "1/2") ?channel:(Some "x y") () in
  Printf.printf "app 5 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:(Some "\255\000n") ?version:(Some "\195\169") ?channel:(Some "%s%d") () in
  Printf.printf "app 6 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  let a = App.make ?name:(Some "opencode") ?version:(Some "unknown") ?channel:(Some "unknown") () in
  Printf.printf "app 7 %s %s %s %s\n" (hex a.App.name) (hex a.App.version) (hex a.App.channel) (hex (App.useragent a));
  Printf.printf "concat 0 %s\n" (hex (Filename.concat "a" "b"));
  Printf.printf "concat 1 %s\n" (hex (Filename.concat "a/" "b"));
  Printf.printf "concat 2 %s\n" (hex (Filename.concat "a" "/b"));
  Printf.printf "concat 3 %s\n" (hex (Filename.concat "" "b"));
  Printf.printf "concat 4 %s\n" (hex (Filename.concat "a" ""));
  Printf.printf "concat 5 %s\n" (hex (Filename.concat "." "b"));
  Printf.printf "concat 6 %s\n" (hex (Filename.concat "/" "b"));
  Printf.printf "concat 7 %s\n" (hex (Filename.concat "a//" "b"));
  Printf.printf "concat 8 %s\n" (hex (Filename.concat "a" "./b"));
  Printf.printf "concat 9 %s\n" (hex (Filename.concat "a" "../b"));
  Printf.printf "concat 10 %s\n" (hex (Filename.concat "" ""));
  Printf.printf "concat 11 %s\n" (hex (Filename.concat "/" ""));
  Printf.printf "concat 12 %s\n" (hex (Filename.concat "a/b" "c/d"));
  Printf.printf "dirname 0 %s\n" (hex (Filename.dirname "a/b"));
  Printf.printf "dirname 1 %s\n" (hex (Filename.dirname "b"));
  Printf.printf "dirname 2 %s\n" (hex (Filename.dirname "/b"));
  Printf.printf "dirname 3 %s\n" (hex (Filename.dirname "a/b/c"));
  Printf.printf "dirname 4 %s\n" (hex (Filename.dirname "a/b/"));
  Printf.printf "dirname 5 %s\n" (hex (Filename.dirname "/"));
  Printf.printf "dirname 6 %s\n" (hex (Filename.dirname ""));
  Printf.printf "dirname 7 %s\n" (hex (Filename.dirname "a//b"));
  Printf.printf "dirname 8 %s\n" (hex (Filename.dirname "./b"));
  Printf.printf "dirname 9 %s\n" (hex (Filename.dirname "../b"));
  Printf.printf "dirname 10 %s\n" (hex (Filename.dirname "a/./b"));
  Printf.printf "dirname 11 %s\n" (hex (Filename.dirname "//a//b//"));
  Printf.printf "dirname 12 %s\n" (hex (Filename.dirname "."));
  show_pty 0 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 1 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034exited\034, \034pid\034: 42, \034exitCode\034: 0}";
  show_pty 2 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 0}";
  show_pty 3 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 3.0}";
  show_pty 4 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 100.0}";
  show_pty 5 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: -0.0}";
  show_pty 6 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: -1}";
  show_pty 7 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 1.5}";
  show_pty 8 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: \03442\034}";
  show_pty 9 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: null}";
  show_pty 10 "{\034id\034: \034pty\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 11 "{\034id\034: \034ptyx\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 12 "{\034id\034: \034pt\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 13 "{\034id\034: \034PTY1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 14 "{\034id\034: \034\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 15 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034Running\034, \034pid\034: 42}";
  show_pty 16 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034\034, \034pid\034: 42}";
  show_pty 17 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 18 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, 1], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 19 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: \034a\034, \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 20 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [null], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 21 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034exitCode\034: null}";
  show_pty 22 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034exitCode\034: -2}";
  show_pty 23 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034exitCode\034: 1.5}";
  show_pty 24 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034exitCode\034: \0340\034}";
  show_pty 25 "{\034id\034: \034pty1\034, \034title\034: \034\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 26 "{\034id\034: \034pty1\034, \034title\034: 1, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 27 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034extra\034: {\034x\034: 1}}";
  show_pty 28 "{\034id\034:\034pty1\034}";
  show_pty 29 "[]";
  show_pty 30 "null";
  show_pty 31 "\034pty1\034";
  show_pty 32 "42";
  show_pty 33 "{\034id\034:\034bad\034,\034id\034:\034pty9\034,\034title\034:\034t\034,\034command\034:\034c\034,\034args\034:[],\034cwd\034:\034/\034,\034status\034:\034exited\034,\034pid\034:1,\034exitCode\034:7}";
  show_pty 34 "{\034id\034:\034pty9\034,\034id\034:\034bad\034,\034title\034:\034t\034,\034command\034:\034c\034,\034args\034:[],\034cwd\034:\034/\034,\034status\034:\034exited\034,\034pid\034:1}";
  show_pty 35 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 9007199254740991}";
  show_pty 36 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 9007199254740992}";
  show_pty 37 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 38 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 39 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034\034, \034x y\034, \034\092u00e9\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42}";
  show_pty 40 "{\034id\034: \034pty1\034, \034title\034: \034t\034, \034command\034: \034c\034, \034args\034: [\034a\034, \034b\034], \034cwd\034: \034/w\034, \034status\034: \034running\034, \034pid\034: 42, \034exitCode\034: 9007199254740991}";
  show_att 0 ({ Session_view.idle = None; viewed = None; outcome = None; updated = 5L });
  show_att 1 (Session_view.view ({ Session_view.idle = (Some (10L)); viewed = None; outcome = None; updated = 5L }) ~idle:(10L));
  show_att 2 (Session_view.view ({ Session_view.idle = (Some (10L)); viewed = (Some (3L)); outcome = None; updated = 5L }) ~idle:(8L));
  show_att 3 (Session_view.view ({ Session_view.idle = (Some (10L)); viewed = (Some (8L)); outcome = None; updated = 5L }) ~idle:(5L));
  show_att 4 (Session_view.view ({ Session_view.idle = (Some (10L)); viewed = (Some (10L)); outcome = None; updated = 5L }) ~idle:(10L));
  show_att 5 (Session_view.view ({ Session_view.idle = (Some (10L)); viewed = (Some (3L)); outcome = None; updated = 5L }) ~idle:(11L));
  show_att 6 (Session_view.view ({ Session_view.idle = None; viewed = (Some (3L)); outcome = None; updated = 5L }) ~idle:(3L));
  show_att 7 (Session_view.execution_succeeded ({ Session_view.idle = (Some (10L)); viewed = None; outcome = (Some "failed"); updated = 5L }) ~now:(9L));
  show_att 8 (Session_view.execution_failed ({ Session_view.idle = (Some (10L)); viewed = (Some (10L)); outcome = None; updated = 5L }) ~now:(10L));
  show_att 9 (Session_view.execution_interrupted ({ Session_view.idle = (Some (10L)); viewed = None; outcome = None; updated = 5L }) ~now:(20L) ~reason:"shutdown");
  show_att 10 (Session_view.execution_interrupted ({ Session_view.idle = (Some (10L)); viewed = None; outcome = None; updated = 5L }) ~now:(20L) ~reason:"user");
  show_att 11 (Session_view.execution_interrupted ({ Session_view.idle = (Some (10L)); viewed = None; outcome = (Some "succeeded"); updated = 5L }) ~now:(20L) ~reason:"");
  show_att 12 (Session_view.view ({ Session_view.idle = (Some (-5L)); viewed = (Some (-10L)); outcome = None; updated = 0L }) ~idle:(-7L));
  show_att 13 ({ Session_view.idle = (Some (0L)); viewed = (Some (0L)); outcome = None; updated = 0L });
  show_att 14 ({ Session_view.idle = (Some (0L)); viewed = None; outcome = None; updated = 0L });
  show_att 15 ({ Session_view.idle = None; viewed = (Some (0L)); outcome = None; updated = 0L });
  show_att 100 (Session_view.empty ~updated:7L);
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(10L) ~outcome:"succeeded" ~reason:""; show_sess 0 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(11L) ~outcome:"succeeded" ~reason:""; show_sess 1 s;
  let s = { Session.outcome = (Some "failed"); time_updated = 7L; time_idle = (Some (10L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(5L) ~outcome:"interrupted" ~reason:"shutdown"; show_sess 2 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(5L) ~outcome:"interrupted" ~reason:"user"; show_sess 3 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (9223372036854775807L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(5L) ~outcome:"failed" ~reason:""; show_sess 4 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = None; time_viewed = None } in
  Session_view.apply_execution s ~now:(5L) ~outcome:"weird" ~reason:"x"; show_sess 5 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = None; time_viewed = None } in
  Session_view.apply_execution s ~now:(5L) ~outcome:"interrupted" ~reason:"shutdown"; show_sess 6 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = (Some (3L)) } in
  Session_view.apply_view s ~idle:(8L); show_sess 7 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = (Some (3L)) } in
  Session_view.apply_view s ~idle:(11L); show_sess 8 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = None; time_viewed = (Some (3L)) } in
  Session_view.apply_view s ~idle:(3L); show_sess 9 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (10L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(10L) ~outcome:"interrupted" ~reason:"shutdown"; show_sess 10 s;
  let s = { Session.outcome = None; time_updated = 7L; time_idle = (Some (-1L)); time_viewed = None } in
  Session_view.apply_execution s ~now:(-1L) ~outcome:"failed" ~reason:""; show_sess 11 s;
  List.iteri (fun i (name, desc, schema) ->
    Printf.printf "tool %d %s %s %s\n" i (hex name) (hex desc) (hex (msg_json_to_string schema))) Tool_wire.overrides;
  Printf.printf "tool-year 1999 %s\n" (hex (let (_, d, _) = List.nth Tool_wire.overrides 8 in
    let cur = string_of_int ((Unix.localtime (Unix.time ())).Unix.tm_year + 1900) in
    let i = try String.index_from d 0 cur.[0] with _ -> 0 in
    let rec find i = if String.sub d i (String.length cur) = cur then i else find (i+1) in
    let i = find i in String.sub d 0 i ^ "1999" ^ String.sub d (i + String.length cur) (String.length d - i - String.length cur)));
  Printf.printf "tool-year 2030 %s\n" (hex (let (_, d, _) = List.nth Tool_wire.overrides 8 in
    let cur = string_of_int ((Unix.localtime (Unix.time ())).Unix.tm_year + 1900) in
    let i = try String.index_from d 0 cur.[0] with _ -> 0 in
    let rec find i = if String.sub d i (String.length cur) = cur then i else find (i+1) in
    let i = find i in String.sub d 0 i ^ "2030" ^ String.sub d (i + String.length cur) (String.length d - i - String.length cur)));
  Printf.printf "tool-year 0 %s\n" (hex (let (_, d, _) = List.nth Tool_wire.overrides 8 in
    let cur = string_of_int ((Unix.localtime (Unix.time ())).Unix.tm_year + 1900) in
    let i = try String.index_from d 0 cur.[0] with _ -> 0 in
    let rec find i = if String.sub d i (String.length cur) = cur then i else find (i+1) in
    let i = find i in String.sub d 0 i ^ "0" ^ String.sub d (i + String.length cur) (String.length d - i - String.length cur)));
  Printf.printf "tool-year -5 %s\n" (hex (let (_, d, _) = List.nth Tool_wire.overrides 8 in
    let cur = string_of_int ((Unix.localtime (Unix.time ())).Unix.tm_year + 1900) in
    let i = try String.index_from d 0 cur.[0] with _ -> 0 in
    let rec find i = if String.sub d i (String.length cur) = cur then i else find (i+1) in
    let i = find i in String.sub d 0 i ^ "-5" ^ String.sub d (i + String.length cur) (String.length d - i - String.length cur)));
  Printf.printf "which 0 %s\n" (show_opt (Which_util.which "tool"));
  Printf.printf "which 1 %s\n" (show_opt (Which_util.which "plain"));
  Printf.printf "which 2 %s\n" (show_opt (Which_util.which "missing"));
  Printf.printf "which 3 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "tool"));
  Printf.printf "which 4 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "plain"));
  Printf.printf "which 5 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "dirtool"));
  Printf.printf "which 6 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "link"));
  Printf.printf "which 7 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "dangle"));
  Printf.printf "which 8 %s\n" (show_opt (Which_util.which ?env:(Some [("Path","which_root/a")]) "tool"));
  Printf.printf "which 9 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","");("Path","which_root/a")]) "tool"));
  Printf.printf "which 10 %s\n" (show_opt (Which_util.which ?env:(Some []) "tool"));
  Printf.printf "which 11 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a:which_root/b")]) "tool"));
  Printf.printf "which 12 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/b:which_root/a")]) "tool"));
  Printf.printf "which 13 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH",":which_root/a")]) "tool"));
  Printf.printf "which 14 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a:")]) "tool"));
  Printf.printf "which 15 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","")]) "tool"));
  Printf.printf "which 16 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) ?bin:(Some "which_root/bin") "tool"));
  Printf.printf "which 17 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/zz")]) ?bin:(Some "which_root/bin") "tool"));
  Printf.printf "which 18 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","")]) ?bin:(Some "which_root/bin") "tool"));
  Printf.printf "which 19 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) ?bin:(Some "") "tool"));
  Printf.printf "which 20 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/zz")]) ?bin:(Some "") "tool"));
  Printf.printf "which 21 %s\n" (show_opt (Which_util.which ?bin:(Some "which_root/bin") "missing"));
  Printf.printf "which 22 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "which_root/a/tool"));
  Printf.printf "which 23 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "which_root/a/plain"));
  Printf.printf "which 24 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "/nonexistent/tool"));
  Printf.printf "which 25 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a/")]) "tool"));
  Printf.printf "which 26 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root//a")]) "tool"));
  Printf.printf "which 27 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) ""));
  Printf.printf "which 28 %s\n" (show_opt (Which_util.which ?env:(Some [("PATH","which_root/a")]) "./tool"));
  Printf.printf "which 29 %s\n" (show_opt (Which_util.which ?env:(Some [("path","which_root/a")]) "tool"));
  Printf.printf "alias %b %b\n" (Which_util.is_app_execution_alias "x") (Which_util.is_app_execution_alias "");
  Printf.printf "logfile 0 %s\n" (hex (Logging.file ~local:true ~channel:"local" ()));
  Printf.printf "logfile 1 %s\n" (hex (Logging.file ~local:false ~channel:"local" ()));
  Printf.printf "logfile 2 %s\n" (hex (Logging.file ~local:true ~channel:"" ()));
  Printf.printf "logfile 3 %s\n" (hex (Logging.file ~local:true ~channel:"a/b c.d_e-f" ()));
  Printf.printf "logfile 4 %s\n" (hex (Logging.file ~local:false ~channel:"x" ()));
  Printf.printf "logfile 5 %s\n" (hex (Logging.file ~local:true ~channel:"UPPER_lower-1.2" ()));
  Printf.printf "logfile 6 %s\n" (hex (Logging.file ~local:true ~channel:"\255\128" ()));
  Printf.printf "logfile 7 %s\n" (hex (Logging.file ~local:true ~channel:"a:b;c" ()));
  Printf.printf "trimdue 0 %b\n" (Logging.trim_due ~last:(0.0) ~now:(3599.9));
  Printf.printf "trimdue 1 %b\n" (Logging.trim_due ~last:(0.0) ~now:(3600.0));
  Printf.printf "trimdue 2 %b\n" (Logging.trim_due ~last:(100.0) ~now:(50.0));
  Printf.printf "trimdue 3 %b\n" (Logging.trim_due ~last:(0.0) ~now:(infinity));
  Printf.printf "trimdue 4 %b\n" (Logging.trim_due ~last:(nan) ~now:(1.0));
  Printf.printf "trimdue 5 %b\n" (Logging.trim_due ~last:(1.0) ~now:(nan));
  Printf.printf "trimdue 6 %b\n" (Logging.trim_due ~last:(-3600.0) ~now:(0.0));
  Printf.printf "logconst %d %d %d %g %s %s %s %s\n" Logging.capacity Logging.log_max_bytes Logging.log_keep_bytes
    Logging.log_trim_interval_seconds (Logging.level_name Logging.Debug) (Logging.level_name Logging.Info)
    (Logging.level_name Logging.Warn) (Logging.level_name Logging.Error);
  Logging.set_sink (Some (fun l -> Printf.printf "sink[%s]\n%!" (hex l)));
  Logging.log Logging.Info "a\n\nb\n";
  Logging.warn "";
  Logging.error "x\ry";
  Logging.debug "\n\n";
  Printf.printf "recent1 %s\n" (String.concat "|" (List.map hex (Logging.recent ())));
  for i = 1 to 205 do Logging.debug (Printf.sprintf "m%d" i) done;
  let r = Logging.recent () in
  Printf.printf "ring len=%d first=%s last=%s\n" (List.length r) (hex (List.hd r)) (hex (List.nth r 199));
  Logging.set_sink None;
  Printf.printf "before-stderr\n%!";
  Logging.info "to-stderr\nsecond";
  Printf.printf "after-stderr recent-last=%s\n" (hex (List.nth (Logging.recent ()) 199));
  Logging.set_sink (Some (fun l -> Printf.printf "sink2[%s]\n%!" (hex l)));
  Logging.info "again";
  Printf.printf "recent-final len=%d last=%s\n" (List.length (Logging.recent ()))
    (hex (List.nth (Logging.recent ()) 199));
  Printf.printf "prefix 0 %s\n" (show_opt (Kv.prefix_end ""));
  Printf.printf "prefix 1 %s\n" (show_opt (Kv.prefix_end "a"));
  Printf.printf "prefix 2 %s\n" (show_opt (Kv.prefix_end "ab"));
  Printf.printf "prefix 3 %s\n" (show_opt (Kv.prefix_end "\192\128"));
  Printf.printf "prefix 4 %s\n" (show_opt (Kv.prefix_end "\255\128\128\128"));
  Printf.printf "prefix 5 %s\n" (show_opt (Kv.prefix_end "\224\128\128"));
  Printf.printf "prefix 6 %s\n" (show_opt (Kv.prefix_end "\195\169"));
  Printf.printf "prefix 7 %s\n" (show_opt (Kv.prefix_end "\244\143\191\191"));
  Printf.printf "prefix 8 %s\n" (show_opt (Kv.prefix_end "a\244\143\191\191"));
  Printf.printf "prefix 9 %s\n" (show_opt (Kv.prefix_end "\237\159\191"));
  Printf.printf "prefix 10 %s\n" (show_opt (Kv.prefix_end "\238\128\128"));
  Printf.printf "prefix 11 %s\n" (show_opt (Kv.prefix_end "\194\128"));
  Printf.printf "prefix 12 %s\n" (show_opt (Kv.prefix_end "z\194\159"));
  Printf.printf "prefix 13 %s\n" (show_opt (Kv.prefix_end "a/b"));
  Printf.printf "prefix 14 %s\n" (show_opt (Kv.prefix_end "\000"));
  Printf.printf "prefix 15 %s\n" (show_opt (Kv.prefix_end "a\000"));
  Printf.printf "prefix 16 %s\n" (show_opt (Kv.prefix_end "\240\159\152\128"));
  Printf.printf "prefix 17 %s\n" (show_opt (Kv.prefix_end "\223\191"));
  Printf.printf "prefix 18 %s\n" (show_opt (Kv.prefix_end "\239\191\191"));
  Printf.printf "prefix 19 %s\n" (show_opt (Kv.prefix_end "aa\244\143\191\191\244\143\191\191"));
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "{\034a\034:1}")]]];
  Printf.printf "kvget 0 %s\n" (show_json_opt (Kv.get db "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "not json")]]];
  Printf.printf "kvget 1 %s\n" (show_json_opt (Kv.get db "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "not json")]]];
  Printf.printf "kvget 2 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fallback\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[]]];
  Printf.printf "kvget 3 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fallback\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Error (Sqlite_store.Fake_error "x")];
  Printf.printf "kvget 4 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fallback\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[None]]];
  Printf.printf "kvget 5 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fallback\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "1");(Some "2")]]];
  Printf.printf "kvget 6 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fallback\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "\034s\034")];[(Some "2")]]];
  Printf.printf "kvget 7 %s\n" (show_json_opt (Kv.get db "\255key")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "  [1, 2]  ")]]];
  Printf.printf "kvget 8 %s\n" (show_json_opt (Kv.get db "")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "null")]]];
  Printf.printf "kvget 9 %s\n" (show_json_opt (Kv.get db ~on_invalid:(match Json.parse "\034fb\034" with Ok v -> v | Error _ -> Json.Null) "k")); show_log db;
  let db = Sqlite_store.make () in
  Kv.set db "k" (match Json.parse "{\034a\034:[1,2.5,\034x\034]}" with Ok v -> v | Error _ -> Json.Null); show_log db;
  let db = Sqlite_store.make () in
  Kv.set db "" (match Json.parse "null" with Ok v -> v | Error _ -> Json.Null); show_log db;
  let db = Sqlite_store.make () in
  Kv.set db "\000\255" (match Json.parse "\034\195\169\034" with Ok v -> v | Error _ -> Json.Null); show_log db;
  let db = Sqlite_store.make () in
  Kv.set db "k" (match Json.parse "123" with Ok v -> v | Error _ -> Json.Null); show_log db;
  let db = Sqlite_store.make () in Kv.remove db "k"; show_log db;
  let db = Sqlite_store.make () in Kv.remove db ""; show_log db;
  let db = Sqlite_store.make () in Kv.remove db "\255"; show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")];[(Some "b");(Some "2")]]];
  show_scan 0 (Kv.scan db ~prefix:"p" ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "pa");(Some "1")];[(Some "pb");(Some "bad")];[(Some "pc");(Some "3")]]];
  show_scan 1 (Kv.scan db ~prefix:"p" ~limit:(2.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "pa");(Some "1")];[(Some "pb");(Some "2")]]];
  show_scan 2 (Kv.scan db ~prefix:"p" ~after:"pa" ~limit:(1.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Error (Sqlite_store.Fake_error "x")];
  show_scan 3 (Kv.scan db ~prefix:"p" ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[None;(Some "1")];[(Some "pb");None];[(Some "pc");(Some "3");(Some "x")];[(Some "pd");(Some "4")]]];
  show_scan 4 (Kv.scan db ~prefix:"" ~limit:(10.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 5 (Kv.scan db ~prefix:"" ~limit:(0.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")];[(Some "b");(Some "2")]]];
  show_scan 6 (Kv.scan db ~prefix:"" ~limit:(0.5) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 7 (Kv.scan db ~prefix:"" ~limit:(nan) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 8 (Kv.scan db ~prefix:"" ~limit:(infinity) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 9 (Kv.scan db ~prefix:"" ~limit:(1e+30) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 10 (Kv.scan db ~prefix:"" ~limit:(4.611686018427388e+18) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 11 (Kv.scan db ~prefix:"" ~limit:(999.9) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")]]];
  show_scan 12 (Kv.scan db ~prefix:"" ~limit:(-5.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")];[(Some "b");(Some "2")];[(Some "c");(Some "3")]]];
  show_scan 13 (Kv.scan db ~prefix:"\195\169" ~after:"\195\169x" ~limit:(2.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")];[None;(Some "2")]]];
  show_scan 14 (Kv.scan db ~prefix:"" ~limit:(1.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Ok [[(Some "a");(Some "1")];[(Some "b")]]];
  show_scan 15 (Kv.scan db ~prefix:"" ~limit:(1.0) ()); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [
    Ok [[(Some "pa");(Some "1")];[(Some "pb");(Some "2")]]; Ok [[(Some "pc");(Some "3")]] ];
  Printf.printf "kvall %s\n" (show_entries (Kv.scan_all db ~limit:1. "p")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.query_responses <- [Error (Sqlite_store.Fake_error "x")];
  Printf.printf "kvall-err %s\n" (show_entries (Kv.scan_all db "p")); show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.exec_responses <- [Ok ["k"]];
  let lease = Kv.Leader_lease.make db ~key:"lease" ~owner:"owner1" ~ttl:(5000) in
  Printf.printf "lease 0 %b\n" (Kv.Leader_lease.claim lease (1000));
  Kv.Leader_lease.release lease; show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.exec_responses <- [Ok []];
  let lease = Kv.Leader_lease.make db ~key:"lease" ~owner:"owner1" ~ttl:(5000) in
  Printf.printf "lease 1 %b\n" (Kv.Leader_lease.claim lease (1000));
  Kv.Leader_lease.release lease; show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.exec_responses <- [Error (Sqlite_store.Fake_error "x")];
  let lease = Kv.Leader_lease.make db ~key:"lease" ~owner:"o" ~ttl:(1) in
  Printf.printf "lease 2 %b\n" (Kv.Leader_lease.claim lease (2));
  Kv.Leader_lease.release lease; show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.exec_responses <- [Ok ["k";"k2"]];
  let lease = Kv.Leader_lease.make db ~key:"\255" ~owner:"\000o" ~ttl:(-5) in
  Printf.printf "lease 3 %b\n" (Kv.Leader_lease.claim lease (100));
  Kv.Leader_lease.release lease; show_log db;
  let db = Sqlite_store.make () in db.Sqlite_store.exec_responses <- [Ok []];
  let lease = Kv.Leader_lease.make db ~key:"lease" ~owner:"o" ~ttl:(10) in
  Printf.printf "lease 4 %b\n" (Kv.Leader_lease.claim lease (4611686018427387903));
  Kv.Leader_lease.release lease; show_log db;
  show_pref 0 (Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034p\034,\034modelID\034:\034m\034}],\034favorite\034:[],\034variant\034:{\034p/m\034:\034high\034}}" with Ok v -> v | Error _ -> Json.Null));
  show_pref 1 (Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034\034,\034modelID\034:\034m\034},{\034providerID\034:\034p\034},{\034modelID\034:\034m\034},\034x\034,null,{\034providerID\034:\034a\034,\034modelID\034:\034b\034,\034extra\034:1}],\034favorite\034:\034no\034,\034variant\034:{\034\034:\034v\034,\034a/b\034:\034\034,\034c/d\034:1,\034e/f\034:\034default\034}}" with Ok v -> v | Error _ -> Json.Null));
  show_pref 2 (Model_preference.decode (match Json.parse "{}" with Ok v -> v | Error _ -> Json.Null));
  show_pref 3 (Model_preference.decode (match Json.parse "[]" with Ok v -> v | Error _ -> Json.Null));
  show_pref 4 (Model_preference.decode (match Json.parse "null" with Ok v -> v | Error _ -> Json.Null));
  show_pref 5 (Model_preference.decode (match Json.parse "{\034recent\034:null,\034variant\034:[]}" with Ok v -> v | Error _ -> Json.Null));
  show_pref 6 (Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034p\034,\034modelID\034:\034m\034},{\034providerID\034:\034p\034,\034modelID\034:\034m\034}],\034variant\034:{\034p/m\034:\034default\034,\034p/m\034:\034high\034}}" with Ok v -> v | Error _ -> Json.Null));
  show_pref 7 (Model_preference.decode (match Json.parse "{\034favorite\034:[{\034providerID\034:\034\195\169\034,\034modelID\034:\034\195\188\034}]}" with Ok v -> v | Error _ -> Json.Null));
  let pref = Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034p\034,\034modelID\034:\034m\034}],\034favorite\034:[],\034variant\034:{\034p/m\034:\034high\034}}" with Ok v -> v | Error _ -> Json.Null) in
  Printf.printf "resolve 0 %s %s\n" (show_opt (Model_preference.resolve_variant pref { provider_id = "p"; model_id = "m" }))
    (hex (Model_preference.key { provider_id = "p"; model_id = "m" }));
  let pref = Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034p\034,\034modelID\034:\034m\034}],\034favorite\034:[],\034variant\034:{\034p/m\034:\034high\034}}" with Ok v -> v | Error _ -> Json.Null) in
  Printf.printf "resolve 1 %s %s\n" (show_opt (Model_preference.resolve_variant pref { provider_id = "a"; model_id = "b" }))
    (hex (Model_preference.key { provider_id = "a"; model_id = "b" }));
  let pref = Model_preference.decode (match Json.parse "{\034recent\034:[{\034providerID\034:\034p\034,\034modelID\034:\034m\034}],\034favorite\034:[],\034variant\034:{\034p/m\034:\034high\034}}" with Ok v -> v | Error _ -> Json.Null) in
  Printf.printf "resolve 2 %s %s\n" (show_opt (Model_preference.resolve_variant pref { provider_id = "x"; model_id = "y" }))
    (hex (Model_preference.key { provider_id = "x"; model_id = "y" }));
  Printf.printf "norm %s %s %s\n" (show_opt (Model_preference.normalize_variant None))
    (show_opt (Model_preference.normalize_variant (Some "default"))) (show_opt (Model_preference.normalize_variant (Some "")));
  let model p m = { Model_preference.provider_id = p; model_id = m } in
  let many = List.init 12 (fun i -> model "p" (string_of_int i)) in
  Printf.printf "recent-models %s\n" (show_models (Model_preference.recent_models (model "p" "3") many));
  Printf.printf "recent-models2 %s\n" (show_models (Model_preference.recent_models (model "p" "new") []));
  Printf.printf "recent-models3 %s\n" (show_models (Model_preference.recent_models (model "a" "b")
    [model "a" "b"; model "a" "b"; model "c" "d"]));
  Printf.printf "fav1 %s\n" (show_models (Model_preference.favorite_models (model "p" "m")
    [model "p" "m"; model "a" "b"] true));
  Printf.printf "fav2 %s\n" (show_models (Model_preference.favorite_models (model "p" "m")
    [model "p" "m"; model "a" "b"] false));
  Printf.printf "fav3 %s\n" (show_models (Model_preference.favorite_models (model "x" "y") [] true));
  Printf.printf "empty-encode %s\n" (hex (Json.to_string (Model_preference.encode Model_preference.empty)));
  Printf.printf "filepath %s\n" (hex (Model_preference.file_path ()));
  (try Unix.mkdir "pref_root" 0o755 with Unix.Unix_error _ -> ());
  let path = "pref_root/model.json" in
  let read_all p =
    try let ch = open_in_bin p in
      let s = really_input_string ch (in_channel_length ch) in
      close_in ch; hex s
    with _ -> "-" in
  let model p m = { Model_preference.provider_id = p; model_id = m } in
  show_pref 200 (Model_preference.load ~path ());
  Model_preference.save ~path (Model_preference.decode
    (match Json.parse "{\"recent\":[{\"providerID\":\"p\",\"modelID\":\"m\"}],\"favorite\":[],\"variant\":{\"p/m\":\"high\"}}"
     with Ok v -> v | Error _ -> Json.Null));
  Printf.printf "file1 %s\n" (read_all path);
  show_pref 201 (Model_preference.load ~path ());
  Model_preference.save_variant ~path (model "p" "m") (Some "low");
  Printf.printf "file2 %s resolve=%s\n" (read_all path)
    (show_opt (Model_preference.resolve_variant (Model_preference.load ~path ()) (model "p" "m")));
  Model_preference.save_variant ~path (model "p" "m") None;
  Printf.printf "file3 %s resolve=%s\n" (read_all path)
    (show_opt (Model_preference.resolve_variant (Model_preference.load ~path ()) (model "p" "m")));
  Model_preference.save_variant ~path (model "a" "b") (Some "");
  Printf.printf "file4 %s\n" (read_all path);
  Model_preference.add_recent ~path (model "p" "new");
  Model_preference.add_recent ~path (model "p" "new");
  Printf.printf "file5 %s\n" (read_all path);
  Model_preference.set_favorite ~path (model "p" "m") true;
  let t1 = Model_preference.toggle_favorite ~path (model "p" "m") in
  Printf.printf "toggle1 %b file6 %s\n" t1 (read_all path);
  Printf.printf "toggle2 %b\n" (Model_preference.toggle_favorite ~path (model "p" "m"));
  let ch = open_out_bin path in output_string ch "not json"; close_out ch;
  show_pref 202 (Model_preference.load ~path ());
  show_pref 203 (Model_preference.load ~path:"pref_root" ());
  show_pref 204 (Model_preference.load ~path:"pref_root/missing.json" ());
  Model_preference.save ~path:"pref_root/no/dir/model.json" Model_preference.empty;
  Printf.printf "save-nested exists=%b\n" (Sys.file_exists "pref_root/no/dir/model.json");
  Model_preference.save ~path:"pref_root/sub/model.json" Model_preference.empty;
  Printf.printf "save-sub exists=%b file=%s\n" (Sys.file_exists "pref_root/sub/model.json")
    (read_all "pref_root/sub/model.json");
  ()
