(* par760: serve experimental.push stored-row decode shaping.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/src/push/list.ts decodes every kv row with
   Schema.decodeUnknownOption -- decodeStored (Stored struct: id
   Push.DeviceID lowercase UUID, name/callbackURL/phoneKey/
   serverKey/secret strings, platform android|ios, expiresAt/
   createdAt/updatedAt Push.Time = NonNegativeInt, settings
   DeviceSettings {default Level}, sessions Record<string,Bell>,
   paused Boolean), decodeSettings (Push.Settings {paused
   Boolean, until? Time}), decodeBell (Push.Bell {level Level,
   until? Time}). A row that fails decode is absent: readDevices
   drops and removes it, readSessionBells drops and removes the
   bell, readSettings falls back to {paused:false},
   requireDevice answers NotFound. Excess fields are stripped by
   the struct decode, nested too (settings, session bells).
   ococ load_push instead defaulted missing/wrong-typed device
   fields ("" / 0 / "all" / false), kept sessions/settings/bells
   verbatim, and keyed devices by the stored id rather than the
   kv key readDevice resolves. Failures are collected so the red
   count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let future = 9999999999999

let device_json ?(id = "123e4567-e89b-12d3-a456-426614174000")
    ?(name = "phone") ?(platform = "ios") ?(expires = future)
    ?(settings = {|{"default":"attention"}|}) ?(sessions = "{}")
    ?(paused = "false") ?(created = 1000) ?(updated = 2000) ?(extra = "")
    () =
  Printf.sprintf
    {|{"id":%S,"name":%S,"platform":%S,"callbackURL":"https://example.com/cb","expiresAt":%d,"phoneKey":"pk","serverKey":"sk","secret":"sec","settings":%s,"sessions":%s,"paused":%s,"createdAt":%d,"updatedAt":%d%s}|}
    id name platform expires settings sessions paused created updated extra

let parse text =
  match Json.parse text with
  | Ok json -> json
  | Error error -> failwith (Json.error_to_string error)

let () =
  let dir = Filename.temp_file "serveq61" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let seed_device key_id json =
    Kv.set db ("push:device:" ^ key_id) (parse json)
  in
  let good = "123e4567-e89b-12d3-a456-426614174000" in
  (* Valid row with excess at every level: kept, excess stripped,
     nested bell/settings reshaped in schema field order. *)
  seed_device good
    (device_json ~extra:{|,"junkTop":1|}
       ~settings:{|{"junk":true,"default":"attention"}|}
       ~sessions:
         {|{"ses_a":{"until":9999999999999,"junk":2,"level":"none"}}|}
       ());
  (* Malformed rows: each must drop whole, never default-fill. *)
  let bad n json =
    let id = Printf.sprintf "123e4567-e89b-12d3-a456-4266141741%02d" n in
    seed_device id json;
    id
  in
  let bad_ids =
    [
      bad 1
        {|{"id":"123e4567-e89b-12d3-a456-426614174101","name":"badmissing","platform":"ios","callbackURL":"https://example.com/cb","expiresAt":9999999999999,"phoneKey":"pk","serverKey":"sk","settings":{"default":"all"},"sessions":{},"paused":false,"createdAt":1,"updatedAt":2}|};
      bad 2 (device_json ~id:"123e4567-e89b-12d3-a456-426614174102"
               ~name:"badplatform" ~platform:"windows" ());
      bad 3 (device_json ~id:"123E4567-E89B-12D3-A456-426614174103"
               ~name:"badupperid" ());
      bad 4 (device_json ~id:"not-a-uuid" ~name:"badid" ());
      bad 5 (device_json ~id:"123e4567-e89b-12d3-a456-426614174105"
               ~name:"badexpires" ~expires:(-5) ());
      bad 6 (device_json ~id:"123e4567-e89b-12d3-a456-426614174106"
               ~name:"badlevel" ~settings:{|{"default":"loud"}|} ());
      bad 7 (device_json ~id:"123e4567-e89b-12d3-a456-426614174107"
               ~name:"badbell"
               ~sessions:{|{"ses_x":{"level":"loud"}}|} ());
      bad 8 (device_json ~id:"123e4567-e89b-12d3-a456-426614174108"
               ~name:"badsessions" ~sessions:{|[]|} ());
      bad 9 (device_json ~id:"123e4567-e89b-12d3-a456-426614174109"
               ~name:"badpaused" ~paused:{|"yes"|} ());
      bad 10 (device_json ~id:"123e4567-e89b-12d3-a456-426614174110"
                ~name:"badcreated" ~created:(-1) ());
      bad 11
        {|{"id":"123e4567-e89b-12d3-a456-426614174111","name":42,"platform":"ios","callbackURL":"https://example.com/cb","expiresAt":9999999999999,"phoneKey":"pk","serverKey":"sk","secret":"sec","settings":{"default":"all"},"sessions":{},"paused":false,"createdAt":1,"updatedAt":2}|};
      bad 12
        {|{"id":"123e4567-e89b-12d3-a456-426614174112","name":"badfloat","platform":"ios","callbackURL":"https://example.com/cb","expiresAt":9999999999999.5,"phoneKey":"pk","serverKey":"sk","secret":"sec","settings":{"default":"all"},"sessions":{},"paused":false,"createdAt":1,"updatedAt":2}|};
    ]
  in
  (* Stored id differs from kv key: readDevice resolves by key,
     info shows the stored id (toDevice over the decoded row). *)
  let key_id = "123e4567-e89b-12d3-a456-426614174200" in
  let stored_id = "123e4567-e89b-12d3-a456-426614174201" in
  seed_device key_id (device_json ~id:stored_id ~name:"mismatch" ());
  (* Session bells: valid excess stripped; malformed dropped. *)
  Kv.set db "push:session:ses_good"
    (parse {|{"until":9999999999999,"junk":3,"level":"all"}|});
  Kv.set db "push:session:ses_badlevel" (parse {|{"level":"loud"}|});
  Kv.set db "push:session:ses_baduntil"
    (parse {|{"level":"all","until":-1}|});
  Kv.set db "push:session:ses_baduntiltype"
    (parse {|{"level":"all","until":"soon"}|});
  Kv.set db "push:session:ses_notobject" (parse {|"all"|});
  Kv.set db "push:session:ses_nolevel" (parse {|{"until":9999999999999}|});
  (* Settings excess stripped, schema order. *)
  Kv.set db "push:settings"
    (parse {|{"junk":4,"until":9999999999999,"paused":true}|});
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.attach_db state db;
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let get () = call "GET" "/api/experimental/push" () in
  let r = get () in
  check "get 200" (r.status = 200);
  check "good device kept" (contains r.body {|"name":"phone"|});
  check "device excess stripped" (not (contains r.body "junkTop"));
  check "settings excess stripped"
    (contains r.body {|"settings":{"default":"attention"}|});
  check "device bell reshaped"
    (contains r.body {|"ses_a":{"level":"none","until":9999999999999}|});
  List.iter
    (fun name ->
      check ("malformed dropped " ^ name) (not (contains r.body name)))
    [
      "badmissing"; "badplatform"; "badupperid"; "badid"; "badexpires";
      "badlevel"; "badbell"; "badsessions"; "badpaused"; "badcreated";
      "badfloat";
    ];
  check "mismatch shows stored id"
    (contains r.body ("\"id\":\"" ^ stored_id ^ "\""));
  check "session bell reshaped"
    (contains r.body {|"ses_good":{"level":"all","until":9999999999999}|});
  List.iter
    (fun name ->
      check ("bad bell dropped " ^ name) (not (contains r.body name)))
    [
      "ses_badlevel"; "ses_baduntil"; "ses_baduntiltype";
      "ses_notobject"; "ses_nolevel";
    ];
  check "settings reshaped"
    (contains r.body {|"settings":{"paused":true,"until":9999999999999}|});
  (* requireDevice: malformed row is not found; mismatch row is
     found by its kv key. *)
  let r =
    call "PATCH"
      ("/api/experimental/push/device/" ^ List.hd bad_ids)
      ~body:{|{"paused":true}|} ()
  in
  check "malformed update 404"
    (r.status = 404 && contains r.body "PushDeviceNotFoundError");
  let r =
    call "PATCH" ("/api/experimental/push/device/" ^ key_id)
      ~body:{|{"paused":true}|} ()
  in
  check "mismatch update by key"
    (r.status = 200 && contains r.body {|"paused":true|}
     && contains r.body ("\"id\":\"" ^ stored_id ^ "\""));
  (* Malformed settings fall back to {paused:false} on reload;
     wrong-typed until likewise. *)
  Kv.set db "push:settings" (parse {|{"paused":"yes","junk":1}|});
  Server_gap.attach_db state db;
  let r = get () in
  check "malformed settings default"
    (contains r.body {|"settings":{"paused":false}|}
     && not (contains r.body "junk"));
  Kv.set db "push:settings"
    (parse {|{"paused":true,"until":-3}|});
  Server_gap.attach_db state db;
  let r = get () in
  check "negative until settings default"
    (contains r.body {|"settings":{"paused":false}|});
  Kv.set db "push:settings" (parse {|{"paused":true,"until":1.5}|});
  Server_gap.attach_db state db;
  let r = get () in
  check "float until settings default"
    (contains r.body {|"settings":{"paused":false}|});
  if !failures = [] then
    Printf.printf "test_par760 ok %d/%d\n" !total !total
  else begin
    Printf.printf "test_par760 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
