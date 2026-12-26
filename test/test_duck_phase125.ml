(* Phase 125: session_message read-face caller rewiring
   to the classified twins (sqlite_store inline
   messages / get_message / message_seq).

   Grep of lib/ after phase 124: event/job/account_state/
   project_directory/workspace/session_part_store/
   session_asset_store have no OCaml callers (wiring
   points only) and mcp_resilience prune only fails to
   prune on a corrupt kv segment.  The heaviest remaining
   silent-loss shape is the core history read face in
   sqlite_store: messages (real caller Store_wiring.
   messages) reads a corrupt session_message or
   session_part segment as Ok [] / partless messages
   silently -- the whole history looks empty --,
   get_message (Store_wiring message_owner) reads it as
   Ok None, and message_seq (acp/run_cmd/session_deep
   fork boundaries) as None, so callers fall back to a
   copy index.  This phase rewires those three reads to
   session_message_list_classified /
   session_part_list_session_classified /
   session_message_get_classified /
   session_part_list_message_classified: result shapes
   keep their form with a classified Error plus a stderr
   line, message_seq keeps its option shape plus the
   stderr line, the broken-backend historical defaults
   are unchanged, and the sqlite path is untouched.
   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase125.exe
     _build/default/test/test_duck_phase125.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

let is_error = function Error _ -> true | Ok _ -> false

let session_row id =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj1"
      | 6 -> Duck_db.Text "s"
      | 7 -> Duck_db.Text "/work/app"
      | 9 -> Duck_db.Text "phase125"
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0"
      | 27 | 28 -> Duck_db.Int 1700000000000L
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let user_data text =
  Json.to_string
    (Json.Object
       [ ("text", Json.String text);
         ( "time",
           Json.Object
             [ ("created", Json.Number "1700000000000") ] ) ])

(* One session, 200 user messages msg00001..msg00200 with
   data text msgvalNNNNN, optionally 200 part rows with
   data "partvalNNNNN" so each table gets its own lazy
   segment. *)
let seed_duck store_path ~parts =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_ensure db ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  die (Duck_domain.session_v2_upsert db (session_row "ses00001"));
  die (Duck_domain.session_message_init db);
  die (Duck_domain.session_part_init db);
  for i = 1 to 200 do
    let mid = Printf.sprintf "msg_%05d" i in
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = mid; sm_session_id = "ses00001";
           sm_type = "user"; sm_seq = i - 1; sm_created = 1L;
           sm_updated = 1L;
           sm_data =
             user_data (Printf.sprintf "msgval%05d" i) });
    if parts then
      die
        (Duck_domain.session_part_insert db
           { Duck_domain.sp_message_id = mid;
             sp_session_id = "ses00001"; sp_ordinal = 0;
             sp_type = "text"; sp_call_id = None;
             sp_created = 1L; sp_updated = 1L;
             sp_data =
               Printf.sprintf "\"partval%05d\"" i })
  done;
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path ~parts marker =
  let duck_path = seed_duck store_path ~parts in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase125" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: order/limit/type, get, seq ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path ~parts:false);
  let store = open_store path in
  check "clean messages asc 200 first/last"
    (match
       Sqlite_store.messages store "ses00001"
         ~order:Session_store.Asc ()
     with
     | Ok rows ->
         List.length rows = 200
         && Message.id (List.hd rows) = "msg_00001"
         && Message.id (List.nth rows 199) = "msg_00200"
     | Error _ -> false);
  check "clean messages desc limit/type, missing session Not_found"
    ((match
        Sqlite_store.messages store "ses00001" ~limit:3 ()
      with
      | Ok rows ->
          List.map Message.id rows
          = [ "msg_00200"; "msg_00199"; "msg_00198" ]
      | Error _ -> false)
     && (match
           Sqlite_store.messages store "ses00001"
             ~order:Session_store.Asc ~type_:"assistant" ()
         with
         | Ok rows -> rows = []
         | Error _ -> false)
     && (match Sqlite_store.messages store "sesmissing" () with
         | Error (Sqlite_store.Not_found _) -> true
         | _ -> false));
  check "clean get_message some/missing, message_seq"
    ((match Sqlite_store.get_message store "msg_00042" with
      | Ok (Some (sid, m)) ->
          sid = "ses00001" && Message.id m = "msg_00042"
      | _ -> false)
     && Sqlite_store.get_message store "msg_missing" = Ok None
     && Sqlite_store.message_seq store "ses00001" "msg_00042"
        = Some 41
     && Sqlite_store.message_seq store "ses00001" "msg_missing"
        = None
     && Sqlite_store.message_seq store "sesother" "msg_00042"
        = None);
  Sqlite_store.close store;

  (* ---- corrupt session_message segment: no silent
     empty history / Ok None / silent None seq ---- *)
  let path = at "corrupt_msg.db" in
  let duck_path = corrupt_with path ~parts:false "msgval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.messages store "ses00001"
          ~order:Session_store.Asc ())
  in
  check "corrupt message: messages Error, stderr reports failure"
    (is_error rows && contains err "session_message"
     && contains err "failed");
  let got, err =
    capture_stderr dir (fun () ->
        Sqlite_store.get_message store "msg_00042")
  in
  check "corrupt message: get_message Error, stderr reports"
    (is_error got && contains err "session_message"
     && contains err "failed");
  let seq, err =
    capture_stderr dir (fun () ->
        Sqlite_store.message_seq store "ses00001" "msg_00042")
  in
  check "corrupt message: message_seq None shape, stderr reports"
    (seq = None && contains err "session_message"
     && contains err "failed" && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- corrupt session_part segment: messages must not
     silently drop parts, get_message must not either ---- *)
  let path = at "corrupt_part.db" in
  let duck_path = corrupt_with path ~parts:true "partval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let rows, err =
    capture_stderr dir (fun () ->
        Sqlite_store.messages store "ses00001"
          ~order:Session_store.Asc ())
  in
  check "corrupt part: messages Error, stderr reports failure"
    (is_error rows && contains err "session_part"
     && contains err "failed");
  let got, err =
    capture_stderr dir (fun () ->
        Sqlite_store.get_message store "msg_00042")
  in
  check "corrupt part: get_message Error, stderr reports, zero writes"
    (is_error got && contains err "session_part"
     && contains err "failed" && read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  ignore
    (Sqlite_store.upsert_project store ~id:"proj1"
       ~worktree:"/work" ());
  let location =
    { Sqlite_store.project_id = "proj1"; directory = "/work";
      slug = "s"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  check "sqlite create/append/messages/get/seq unchanged"
    (Result.is_ok
       (Sqlite_store.put_session store ~location
          (Session.create ~title:"phase125" "ses00125"))
     && Result.is_ok
          (Sqlite_store.append_message store "ses00125"
             (Message.user ~id:"msg_00125" "hello125"))
     && (match
           Sqlite_store.messages store "ses00125"
             ~order:Session_store.Asc ()
         with
         | Ok [ m ] -> Message.id m = "msg_00125"
         | _ -> false)
     && (match Sqlite_store.get_message store "msg_00125" with
         | Ok (Some (sid, m)) ->
             sid = "ses00125" && Message.id m = "msg_00125"
         | _ -> false)
     && Sqlite_store.get_message store "msg_missing" = Ok None
     && Sqlite_store.message_seq store "ses00125" "msg_00125"
        = Some 0);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
