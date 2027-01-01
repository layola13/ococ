(* par773: serve experimental.session.instructions.entry
   list/put/remove over the instruction_entry table.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/session.ts requireSession then
   core/session/instruction-entry.ts -- list reads the session's
   rows with removed=false ordered by key asc ({key, value},
   value may be JSON null); put upserts on (session_id, key)
   setting value/removed=false, bumping time_updated only when
   the row was removed or the value changed (time_created is
   preserved on conflict); remove only tombstones an existing
   not-removed row (value=NULL, removed=true, time_updated=now),
   removing an absent/already-removed key is a no-op creating
   no row. The true gap: ococ kept entries in a process-local
   Hashtbl only, so rows already in the table (another process,
   a restart, the original binary) were invisible, puts never
   persisted, and removes left no tombstone.
   ococ-internal rows in the same table carry slash keys
   (core/codemode) that the Key pattern can never name; they
   must not leak into the API list.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let index_of haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    if i + n > h then -1
    else if String.sub haystack i n = needle then i
    else go (i + 1)
  in
  go 0

let () =
  let dir = Filename.temp_file "par773" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, sandboxes, time_created, \
        time_updated) VALUES ('proj_773', %s, '[]', 1, 1);"
       (Sqlite_store.sql_text dir));
  Server_gap.default_state.Server_gap.directory <- dir;
  Server_gap.default_state.Server_gap.project_id <- "proj_773";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_773"
      ~version:"2.6.6" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-type: \
              application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  List.iter
    (fun sid ->
      let r =
        call "POST" "/api/session"
          ~body:(Printf.sprintf {|{"id":"%s"}|} sid)
          ()
      in
      check ("create " ^ sid) (r.status < 300))
    [ "ses_773"; "ses_other773" ];
  List.iter
    (fun sid ->
      exec
        (Printf.sprintf
           "INSERT OR IGNORE INTO session_v2 (id, project_id, slug, \
            directory, version, time_created, time_updated) VALUES \
            (%s, 'proj_773', 's', %s, '2.6.6', 1, 1);"
           (Sqlite_store.sql_text sid) (Sqlite_store.sql_text dir)))
    [ "ses_773"; "ses_other773" ];
  let seed session_id key value removed =
    exec
      (Printf.sprintf
         "INSERT INTO instruction_entry (session_id, key, value, \
          removed, time_created, time_updated) VALUES (%s, %s, %s, %d, \
          1000, 1000);"
         (Sqlite_store.sql_text session_id) (Sqlite_store.sql_text key)
         (match value with
          | Some text -> Sqlite_store.sql_text text
          | None -> "NULL")
         removed)
  in
  seed "ses_773" "b-key" (Some {|"seed-b"|}) 0;
  seed "ses_773" "a-key" (Some {|{"n":1}|}) 0;
  seed "ses_773" "gone" (Some {|"x"|}) 1;
  seed "ses_773" "nullkey" None 0;
  seed "ses_773" "core/codemode" (Some {|"internal"|}) 0;
  seed "ses_other773" "a-key" (Some {|"other"|}) 0;
  let row session_id key =
    match
      Sqlite_store.query db
        [ "value"; "removed"; "time_created"; "time_updated" ]
        (Printf.sprintf
           "FROM instruction_entry WHERE session_id = %s AND key = %s"
           (Sqlite_store.sql_text session_id)
           (Sqlite_store.sql_text key))
    with
    | Ok [ row ] -> Some row
    | Ok _ -> None
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let entries sid =
    "/api/experimental/session/" ^ sid ^ "/instructions/entries"
  in
  (* Seeded rows list key-sorted, removed/internal/other-session
     rows excluded, JSON null value round-trips. *)
  let r = call "GET" (entries "ses_773") () in
  check
    (Printf.sprintf "seeded list 200 (got %d %s)" r.status r.body)
    (r.status = 200
     && contains r.body {|{"key":"a-key","value":{"n":1}}|}
     && contains r.body {|{"key":"b-key","value":"seed-b"}|}
     && contains r.body {|{"key":"nullkey","value":null}|}
     && index_of r.body "a-key" < index_of r.body "b-key"
     && index_of r.body "b-key" < index_of r.body "nullkey"
     && not (contains r.body "gone")
     && not (contains r.body "internal")
     && not (contains r.body "other"));
  let r = call "GET" (entries "ses_other773") () in
  check "other session list isolated"
    (r.status = 200 && contains r.body {|"value":"other"|}
     && not (contains r.body "seed-b"));
  (* Put persists a new row. *)
  let r =
    call "PUT" (entries "ses_773" ^ "/c-key") ~body:{|{"value":[1,2]}|} ()
  in
  check "put new 204" (r.status = 204);
  check "put new row persisted"
    (match row "ses_773" "c-key" with
     | Some [ Some "[1,2]"; Some "0"; Some created; Some updated ] ->
         created = updated && int_of_string created > 1000
     | _ -> false);
  (* Same-value put does not bump time_updated; changed does,
     preserving time_created. *)
  let r =
    call "PUT" (entries "ses_773" ^ "/b-key") ~body:{|{"value":"seed-b"}|} ()
  in
  check "put same 204" (r.status = 204);
  check "put same no bump"
    (row "ses_773" "b-key"
     = Some [ Some {|"seed-b"|}; Some "0"; Some "1000"; Some "1000" ]);
  let r =
    call "PUT" (entries "ses_773" ^ "/b-key")
      ~body:{|{"value":"seed-b2"}|} ()
  in
  check "put changed 204" (r.status = 204);
  check "put changed bumps, created preserved"
    (match row "ses_773" "b-key" with
     | Some [ Some {|"seed-b2"|}; Some "0"; Some "1000"; Some updated ] ->
         int_of_string updated > 1000
     | _ -> false);
  (* Null over null: no bump. Null over a value: NULL stored,
     bumped, listed as JSON null. *)
  let r =
    call "PUT" (entries "ses_773" ^ "/nullkey") ~body:{|{"value":null}|} ()
  in
  check "put null over null 204" (r.status = 204);
  check "put null over null no bump"
    (row "ses_773" "nullkey"
     = Some [ None; Some "0"; Some "1000"; Some "1000" ]);
  let r =
    call "PUT" (entries "ses_773" ^ "/a-key") ~body:{|{"value":null}|} ()
  in
  check "put null over value 204" (r.status = 204);
  check "put null over value bumps"
    (match row "ses_773" "a-key" with
     | Some [ None; Some "0"; Some "1000"; Some updated ] ->
         int_of_string updated > 1000
     | _ -> false);
  (* Remove tombstones; re-remove is a no-op; removing an absent
     key creates no row. *)
  let r = call "DELETE" (entries "ses_773" ^ "/c-key") () in
  check "remove 204" (r.status = 204);
  let removed_row = row "ses_773" "c-key" in
  check "remove tombstone"
    (match removed_row with
     | Some [ None; Some "1"; Some _; Some _ ] -> true
     | _ -> false);
  let r = call "DELETE" (entries "ses_773" ^ "/c-key") () in
  check "re-remove 204 no-op"
    (r.status = 204 && row "ses_773" "c-key" = removed_row);
  let r = call "DELETE" (entries "ses_773" ^ "/never-key") () in
  check "remove absent 204 no row"
    (r.status = 204 && row "ses_773" "never-key" = None);
  let r = call "GET" (entries "ses_773") () in
  check "list after remove"
    (r.status = 200 && not (contains r.body "c-key")
     && contains r.body {|{"key":"a-key","value":null}|}
     && contains r.body {|"value":"seed-b2"|});
  (* Put revives a removed row, preserving time_created. *)
  let r =
    call "PUT" (entries "ses_773" ^ "/gone") ~body:{|{"value":"back"}|} ()
  in
  check "put revive 204" (r.status = 204);
  check "put revive row"
    (match row "ses_773" "gone" with
     | Some [ Some {|"back"|}; Some "0"; Some "1000"; Some updated ] ->
         int_of_string updated > 1000
     | _ -> false);
  (* Unknown session still 404s on all three; oversized value
     still 413s and writes nothing. *)
  List.iter
    (fun (name, method_, path, body) ->
      let r = call method_ path ~body () in
      check
        (Printf.sprintf "%s (got %d %s)" name r.status r.body)
        (r.status = 404 && contains r.body "SessionNotFoundError"))
    [
      ("unknown list", "GET", entries "ses_missing773", "");
      ( "unknown put",
        "PUT",
        entries "ses_missing773" ^ "/k",
        {|{"value":1}|} );
      ("unknown remove", "DELETE", entries "ses_missing773" ^ "/k", "");
    ];
  let big = String.make 262145 'x' in
  let r =
    call "PUT" (entries "ses_773" ^ "/big-key")
      ~body:(Printf.sprintf {|{"value":"%s"}|} big)
      ()
  in
  check
    (Printf.sprintf "oversized 413 (got %d)" r.status)
    (r.status = 413 && contains r.body "InstructionEntryValueTooLargeError"
     && row "ses_773" "big-key" = None);
  if !failures <> [] then begin
    Printf.eprintf "test_par773: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par773 ok (%d checks)\n" !total
