(* audit-sqlite-stale: stale fields must not migrate onto a new
   tool call when a stored assistant row is rewritten.

   merge_unknown (par725) merges the old row under the new
   encoding so unknown nested fields survive a rewrite. It
   matched parts by ordinal and recursed into free-form records
   (state.metadata / state.input / native), so:
   - a NEW tool call (different call id) landing at the same
     ordinal inherited the previous call's unknown fields and
     metadata/input keys;
   - deleting a metadata/input/native key on the SAME call
     resurrected it from the old row;
   - reordering two calls swapped their unknown fields.
   Unknown fields of the same call must still survive (par725). *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("audit-sqlite-stale: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let get_ok = function
  | Ok value -> value
  | Error error -> failwith (Sqlite_store.error_to_string error)

let tmpdir () =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("audit-stale-" ^ string_of_int (Unix.getpid ()) ^ "-"
     ^ string_of_int (Random.int 1_000_000_000))
  in
  Unix.mkdir dir 0o700;
  dir

let model = { Message.id = "m1"; providerID = "p1"; variant = None }

let tool_part ~id ~input ~metadata ~output =
  Message.Tool
    {
      id;
      name = "read";
      executed = None;
      native = None;
      state =
        Message.Completed
          {
            input;
            content = [ Message.ToolText { text = output } ];
            metadata;
          };
      time_created = 1100L;
      time_ran = Some 1150L;
      time_completed = Some 1200L;
    }

let assistant_msg ~id ~metadata ~native content =
  Message.assistant ~id ?metadata ?native ~agent:"build" ~model
    ~time_created:1100L content

let () =
  Random.self_init ();
  let dir = tmpdir () in
  let db_path = Filename.concat dir "test.db" in
  let store = get_ok (Sqlite_store.open_store db_path) in
  let location =
    {
      Sqlite_store.project_id = "proj_stale";
      directory = "/tmp/project";
      slug = "stale";
      version = "2.6.6";
      workspace_id = None;
      path = None;
    }
  in
  get_ok
    (Sqlite_store.upsert_project store ~id:"proj_stale"
       ~worktree:"/tmp/project" ());
  let session =
    get_ok (Sqlite_store.create_session store ~title:"stale" ~location ())
  in
  let session_id = Session.id session in
  let exec sql = ignore (get_ok (Sqlite_store.exec store sql)) in
  let raw_parts message_id =
    get_ok
      (Sqlite_store.exec store
         ("SELECT data FROM session_part WHERE message_id = "
         ^ Sqlite_store.sql_text message_id ^ " ORDER BY ordinal;"))
  in
  let raw_data message_id =
    match
      get_ok
        (Sqlite_store.exec store
           ("SELECT data FROM session_message WHERE id = "
           ^ Sqlite_store.sql_text message_id ^ ";"))
    with
    | [ data ] -> data
    | _ -> failwith ("audit-sqlite-stale: no row " ^ message_id)
  in
  (* Stored row as a previous writer left it: first tool call
     carries unknown part/state/content fields plus free-form
     metadata/input/native keys. *)
  exec
    (Printf.sprintf
       "INSERT INTO session_message (id, session_id, type, seq, \
        time_created, time_updated, data) VALUES ('msg_stale', %s, \
        'assistant', 0, 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"time":{"created":1100},"metadata":{"staleEnv":"e","keepEnv":"k"},"agent":"build","model":{"id":"m1","providerID":"p1","futureModel":"fm"},"native":{"staleNativeEnv":"n"},"content":[]}|}));
  exec
    (Printf.sprintf
       "INSERT INTO session_part (message_id, session_id, ordinal, \
        type, call_id, time_created, time_updated, data) VALUES \
        ('msg_stale', %s, 0, 'tool', 'call_1', 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"type":"tool","id":"call_1","name":"read","futurePart":"fp","native":{"staleNative":"n"},"state":{"status":"completed","futureState":2,"input":{"path":"x","staleInput":"i"},"content":[{"type":"text","text":"ok","futureContent":1}],"metadata":{"staleMeta":"m","keepMeta":"k"}},"time":{"created":1100,"ran":1150,"completed":1200}}|}));

  (* 1. A new tool call replaces the old one at the same ordinal
        in the same message: nothing from call_1 may appear on
        call_2, in raw rows or typed readback. Envelope keys
        deleted in the same rewrite stay deleted too, while the
        envelope's own unknown model field survives. *)
  let replaced =
    assistant_msg ~id:"msg_stale"
      ~metadata:(Some [ ("keepEnv", Message.String "k") ])
      ~native:(Some [])
      [
        tool_part ~id:"call_2"
          ~input:[ ("path", Message.String "y") ]
          ~metadata:(Some [ ("keepMeta", Message.String "k2") ])
          ~output:"fresh";
      ]
  in
  check "replace update lands"
    (get_ok (Sqlite_store.update_message store session_id replaced));
  (match raw_parts "msg_stale" with
   | [ part ] ->
       check "new call id written" (contains part {|"id":"call_2"|});
       check "no stale part unknown on new call"
         (not (contains part "futurePart"));
       check "no stale state unknown on new call"
         (not (contains part "futureState"));
       check "no stale content unknown on new call"
         (not (contains part "futureContent"));
       check "no stale metadata on new call"
         (not (contains part "staleMeta"));
       check "no stale input on new call"
         (not (contains part "staleInput"));
       check "no stale native on new call"
         (not (contains part "staleNative"));
       check "new call metadata kept" (contains part {|"keepMeta":"k2"|})
   | _ -> failwith "audit-sqlite-stale: part count after replace");
  let data = raw_data "msg_stale" in
  check "deleted envelope metadata stays deleted"
    (not (contains data "staleEnv"));
  check "deleted envelope native stays deleted"
    (not (contains data "staleNativeEnv"));
  check "envelope unknown model field still kept"
    (contains data {|"futureModel":"fm"|});
  (match get_ok (Sqlite_store.get_message store "msg_stale") with
   | Some (_, Message.Assistant m) -> (
       match m.content with
       | [ Message.Tool t ] -> (
           check "readback is call_2" (t.id = "call_2");
           match t.state with
           | Message.Completed { input; metadata; _ } ->
               check "readback input has no stale key"
                 (List.assoc_opt "staleInput" input = None);
               check "readback metadata has no stale key"
                 (match metadata with
                  | Some fields ->
                      List.assoc_opt "staleMeta" fields = None
                  | None -> false)
           | _ -> failwith "audit-sqlite-stale: readback state")
       | _ -> failwith "audit-sqlite-stale: readback content")
   | _ -> failwith "audit-sqlite-stale: readback message");

  (* 2. Same call, keys deleted: metadata/input deletions stick,
        but the call's own unknown part/state fields survive
        (par725), and replaced output content does not inherit
        the previous output item's unknown field. *)
  exec
    (Printf.sprintf
       "INSERT INTO session_message (id, session_id, type, seq, \
        time_created, time_updated, data) VALUES ('msg_same', %s, \
        'assistant', 1, 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"time":{"created":1100},"agent":"build","model":{"id":"m1","providerID":"p1"},"content":[]}|}));
  exec
    (Printf.sprintf
       "INSERT INTO session_part (message_id, session_id, ordinal, \
        type, call_id, time_created, time_updated, data) VALUES \
        ('msg_same', %s, 0, 'tool', 'call_1', 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"type":"tool","id":"call_1","name":"read","futurePart":"fp","state":{"status":"completed","futureState":2,"input":{"path":"x","staleInput":"i"},"content":[{"type":"text","text":"ok","futureContent":1}],"metadata":{"staleMeta":"m","keepMeta":"k"}},"time":{"created":1100,"ran":1150,"completed":1200}}|}));
  let same_call =
    assistant_msg ~id:"msg_same" ~metadata:None ~native:None
      [
        tool_part ~id:"call_1"
          ~input:[ ("path", Message.String "x") ]
          ~metadata:(Some [ ("keepMeta", Message.String "k") ])
          ~output:"ok-v2";
      ]
  in
  check "same-call update lands"
    (get_ok (Sqlite_store.update_message store session_id same_call));
  (match raw_parts "msg_same" with
   | [ part ] ->
       check "same call keeps part unknown"
         (contains part {|"futurePart":"fp"|});
       check "same call keeps state unknown"
         (contains part {|"futureState":2|});
       check "same call deleted metadata stays deleted"
         (not (contains part "staleMeta"));
       check "same call deleted input stays deleted"
         (not (contains part "staleInput"));
       check "replaced output drops old content unknown"
         (not (contains part "futureContent"))
   | _ -> failwith "audit-sqlite-stale: part count same call");

  (* 3. Two calls reordered: each keeps its own unknown field,
        neither inherits the other's. *)
  exec
    (Printf.sprintf
       "INSERT INTO session_message (id, session_id, type, seq, \
        time_created, time_updated, data) VALUES ('msg_swap', %s, \
        'assistant', 2, 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"time":{"created":1100},"agent":"build","model":{"id":"m1","providerID":"p1"},"content":[]}|}));
  let insert_part ordinal call_id future meta_key =
    exec
      (Printf.sprintf
         "INSERT INTO session_part (message_id, session_id, ordinal, \
          type, call_id, time_created, time_updated, data) VALUES \
          ('msg_swap', %s, %d, 'tool', '%s', 1100, 1100, %s);"
         (Sqlite_store.sql_text session_id) ordinal call_id
         (Sqlite_store.sql_text
            (Printf.sprintf
               {|{"type":"tool","id":"%s","name":"read","%s":true,"state":{"status":"completed","input":{},"content":[{"type":"text","text":"ok"}],"metadata":{"%s":"v"}},"time":{"created":1100,"completed":1200}}|}
               call_id future meta_key)))
  in
  insert_part 0 "call_a" "futureA" "metaA";
  insert_part 1 "call_b" "futureB" "metaB";
  let swapped =
    assistant_msg ~id:"msg_swap" ~metadata:None ~native:None
      [
        tool_part ~id:"call_b" ~input:[] ~metadata:(Some [])
          ~output:"ok";
        tool_part ~id:"call_a" ~input:[] ~metadata:(Some [])
          ~output:"ok";
      ]
  in
  check "swap update lands"
    (get_ok (Sqlite_store.update_message store session_id swapped));
  (match raw_parts "msg_swap" with
   | [ first; second ] ->
       check "swapped first is call_b" (contains first {|"id":"call_b"|});
       check "call_b keeps own unknown" (contains first "futureB");
       check "call_b has no call_a unknown"
         (not (contains first "futureA"));
       check "call_b deleted metadata stays deleted"
         (not (contains first "metaB"));
       check "swapped second is call_a"
         (contains second {|"id":"call_a"|});
       check "call_a keeps own unknown" (contains second "futureA");
       check "call_a has no call_b unknown"
         (not (contains second "futureB"))
   | _ -> failwith "audit-sqlite-stale: part count swap");
  Sqlite_store.close store;
  print_endline "audit-sqlite-stale ok"
