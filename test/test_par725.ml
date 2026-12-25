(* par725: history rewrite unknown-field preservation + prompt
   restore media blob.

   Original basis (read as text only):
   - prompt/history.tsx parsePromptInfo spreads the parsed
     object ({...prompt, files: mapped}), so the load self-heal
     rewrite and the trim rewrite write unknown top-level and
     nested fields back verbatim; a null files is omitted and a
     server file gains server:"".
   - core session/projector.ts fork copies row.data / part.data
     raw (unknown fields included), except a compaction's
     metadata loses subagents/background and keepID remaps to
     the forked id. Message updates rewrite only the touched
     row.
   - tui prompt/restore.ts + codec.ts restoredPromptInput: a
     media:<hash> file reads its bytes back into a data: uri
     before undo/revert/fork; a gone blob leaves the file out
     with a warning, and a fork (allowMissing:false) rejects
     before forking.

   The replica dropped unknown fields on every typed
   decode/encode round trip (prompt history rewrite, session
   fork copy, compaction/assistant update, save_session cache
   miss) and restored a media: ref as a bare ref, which the
   prompt admission then refused as no-longer-stored. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par725: " ^ name)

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
      ("par725-" ^ string_of_int (Unix.getpid ()) ^ "-"
     ^ string_of_int (Random.int 1_000_000_000))
  in
  Unix.mkdir dir 0o700;
  dir

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let data = really_input_string ic (in_channel_length ic) in
  close_in ic;
  data

let () =
  Random.self_init ();
  (* --- message JSON: unknown top-level fields round-trip --- *)
  let user_json =
    {|{"id":"msg_u1","type":"user","time":{"created":1000},"text":"hi","futureField":{"x":[1,2]},"another":"keep"}|}
  in
  let user = (match Message_json.of_string user_json with Ok m -> m | Error e -> failwith e) in
  let encoded = Message_json.to_string user in
  check "user unknown object kept" (contains encoded {|"futureField":{"x":[1,2]}|});
  check "user unknown string kept" (contains encoded {|"another":"keep"|});
  check "absent known files stays absent"
    (not (contains encoded {|"files"|}));
  let compaction_json =
    {|{"id":"msg_c1","type":"compaction","time":{"created":2000},"status":"completed","reason":"auto","summary":"s","providerContext":[{"role":"user"}],"futureNum":42}|}
  in
  let compaction = (match Message_json.of_string compaction_json with Ok m -> m | Error e -> failwith e) in
  let encoded = Message_json.to_string compaction in
  check "compaction providerContext kept"
    (contains encoded {|"providerContext":[{"role":"user"}]|});
  check "compaction unknown kept" (contains encoded {|"futureNum":42|});

  (* --- sqlite: old rows with unknown fields survive rewrites --- *)
  let dir = tmpdir () in
  let db_path = Filename.concat dir "test.db" in
  let store = get_ok (Sqlite_store.open_store db_path) in
  let location =
    {
      Sqlite_store.project_id = "proj_par725";
      directory = "/tmp/project";
      slug = "par725";
      version = "2.6.6";
      workspace_id = None;
      path = None;
    }
  in
  get_ok
    (Sqlite_store.upsert_project store ~id:"proj_par725"
       ~worktree:"/tmp/project" ());
  let session =
    get_ok
      (Sqlite_store.create_session store ~title:"old" ~location ())
  in
  let session_id = Session.id session in
  (* Rows as a newer writer left them: unknown fields at the top
     level, inside model/tokens, inside a part and its state,
     and in compaction metadata. *)
  let exec sql = ignore (get_ok (Sqlite_store.exec store sql)) in
  let insert_message id type_ seq data =
    exec
      (Printf.sprintf
         "INSERT INTO session_message (id, session_id, type, seq, \
          time_created, time_updated, data) VALUES (%s, %s, %s, %d, \
          1000, 1000, %s);"
         (Sqlite_store.sql_text id)
         (Sqlite_store.sql_text session_id)
         (Sqlite_store.sql_text type_) seq
         (Sqlite_store.sql_text data))
  in
  insert_message "msg_old_user" "user" 0
    {|{"time":{"created":1000},"text":"look","files":[{"mime":"image/png","source":{"type":"inline"},"uri":"media:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"a.png","futureFile":true}],"futureUser":"u"}|};
  insert_message "msg_old_asst" "assistant" 1
    {|{"time":{"created":1100,"completed":1200},"agent":"build","model":{"id":"m1","providerID":"p1","futureModel":"fm"},"content":[],"finish":"stop","tokens":{"input":1,"output":2,"reasoning":0,"cache":{"read":0,"write":0,"futureCache":7},"futureTokens":9},"futureAsst":[3]}|};
  exec
    (Printf.sprintf
       "INSERT INTO session_part (message_id, session_id, ordinal, \
        type, call_id, time_created, time_updated, data) VALUES \
        ('msg_old_asst', %s, 0, 'tool', 'call_1', 1100, 1100, %s);"
       (Sqlite_store.sql_text session_id)
       (Sqlite_store.sql_text
          {|{"type":"tool","id":"call_1","name":"read","futurePart":"fp","state":{"status":"completed","input":{"path":"x"},"content":[{"type":"text","text":"ok","futureContent":1}],"futureState":2},"time":{"created":1100,"completed":1200}}|}));
  insert_message "msg_old_comp" "compaction" 2
    {|{"time":{"created":1300},"status":"running","reason":"manual","summary":"","metadata":{"keepID":"msg_old_user","subagents":["ses_x"],"background":["job1"],"futureMeta":"keep"},"futureComp":true}|};
  let raw_data id =
    match
      get_ok
        (Sqlite_store.exec store
           ("SELECT data FROM session_message WHERE id = "
           ^ Sqlite_store.sql_text id ^ ";"))
    with
    | [ data ] -> data
    | _ -> failwith ("par725: no row " ^ id)
  in
  let raw_part id =
    match
      get_ok
        (Sqlite_store.exec store
           ("SELECT data FROM session_part WHERE message_id = "
           ^ Sqlite_store.sql_text id ^ " ORDER BY ordinal;"))
    with
    | data :: _ -> data
    | [] -> failwith ("par725: no part " ^ id)
  in
  let loaded =
    match get_ok (Sqlite_store.get_session store session_id) with
    | Some session -> session
    | None -> failwith "par725: session vanished"
  in
  check "old history loads" (List.length (Session.history loaded) = 3);
  (* Compaction update (running -> completed) rewrites its row:
     unknown fields stay, the summary lands. *)
  let compaction =
    List.find
      (fun m -> Message.id m = "msg_old_comp")
      (Session.history loaded)
  in
  let completed =
    match compaction with
    | Message.Compaction m ->
        Message.Compaction
          {
            m with
            status =
              Message.Compaction_completed
                {
                  model = None;
                  credentialID = None;
                  native_messages = None;
                  native_extra = [];
                  summary = "done";
                  cost = None;
                  tokens = None;
                };
          }
    | _ -> failwith "par725: not a compaction"
  in
  check "compaction update lands"
    (get_ok (Sqlite_store.update_message store session_id completed));
  let data = raw_data "msg_old_comp" in
  check "compaction summary written" (contains data {|"summary":"done"|});
  check "compaction unknown kept after update"
    (contains data {|"futureComp":true|});
  check "compaction metadata unknown kept"
    (contains data {|"futureMeta":"keep"|});
  (* Assistant update rewrites envelope + parts. *)
  let assistant =
    List.find
      (fun m -> Message.id m = "msg_old_asst")
      (Session.history loaded)
  in
  let assistant =
    match assistant with
    | Message.Assistant m ->
        Message.Assistant { m with finish = Some "length" }
    | _ -> failwith "par725: not an assistant"
  in
  check "assistant update lands"
    (get_ok (Sqlite_store.update_message store session_id assistant));
  let data = raw_data "msg_old_asst" in
  check "assistant finish written" (contains data {|"finish":"length"|});
  check "assistant unknown kept" (contains data {|"futureAsst":[3]|});
  check "model unknown kept" (contains data {|"futureModel":"fm"|});
  check "tokens unknown kept" (contains data {|"futureTokens":9|});
  check "cache unknown kept" (contains data {|"futureCache":7|});
  let part = raw_part "msg_old_asst" in
  check "part unknown kept" (contains part {|"futurePart":"fp"|});
  check "state unknown kept" (contains part {|"futureState":2|});
  check "tool content unknown kept"
    (contains part {|"futureContent":1|});
  (* save_session from a fresh store (cache miss) rewrites every
     message; unknown fields still survive. *)
  Sqlite_store.close store;
  let store = get_ok (Sqlite_store.open_store db_path) in
  let loaded =
    match get_ok (Sqlite_store.get_session store session_id) with
    | Some session -> session
    | None -> failwith "par725: session vanished on reopen"
  in
  (* A different object graph for the same history: decode the
     rows again so physical identity cannot skip the rewrite. *)
  let messages =
    get_ok
      (Sqlite_store.messages store session_id
         ~order:Session_store.Asc ())
  in
  loaded.Session.messages_rev <- List.rev messages;
  ignore
    (get_ok (Sqlite_store.save_session store ~location loaded));
  check "save rewrite keeps user unknown"
    (contains (raw_data "msg_old_user") {|"futureUser":"u"|});
  check "save rewrite keeps file unknown"
    (contains (raw_data "msg_old_user") {|"futureFile":true|});
  check "save rewrite keeps part unknown"
    (contains (raw_part "msg_old_asst") {|"futurePart":"fp"|});

  (* --- fork: raw copy semantics --- *)
  let session_store = Session_store.create_store () in
  ignore (Session_store.put session_store loaded);
  let deep = Session_deep.make_state () in
  Session_deep.attach_db deep store;
  let forked =
    match
      Session_deep.fork deep session_store ~session_id ~before:None
        ~default_location:
          {
            Session_deep.directory = "/tmp/project";
            workspace_id = None;
            project_id = "proj_par725";
            subpath = None;
          }
    with
    | Ok forked -> forked
    | Error _ -> failwith "par725: fork failed"
  in
  ignore
    (get_ok (Sqlite_store.save_session store ~location forked));
  let fork_history = Session.history forked in
  check "fork copied history" (List.length fork_history = 3);
  let fork_user = List.nth fork_history 0 in
  let fork_comp = List.nth fork_history 2 in
  check "fork user unknown kept"
    (contains (raw_data (Message.id fork_user)) {|"futureUser":"u"|});
  check "fork file unknown kept"
    (contains (raw_data (Message.id fork_user)) {|"futureFile":true|});
  let fork_asst = List.nth fork_history 1 in
  check "fork part unknown kept"
    (contains (raw_part (Message.id fork_asst)) {|"futurePart":"fp"|});
  check "fork model unknown kept"
    (contains (raw_data (Message.id fork_asst)) {|"futureModel":"fm"|});
  let comp_data = raw_data (Message.id fork_comp) in
  check "fork compaction unknown kept"
    (contains comp_data {|"futureComp":true|});
  check "fork metadata unknown kept"
    (contains comp_data {|"futureMeta":"keep"|});
  check "fork strips subagents"
    (not (contains comp_data {|"subagents"|}));
  check "fork strips background"
    (not (contains comp_data {|"background"|}));
  check "fork keepID remapped"
    (contains comp_data
       ("\"keepID\":\"" ^ Message.id fork_user ^ "\""));
  Sqlite_store.close store;

  (* --- prompt history rewrite --- *)
  let state_dir = Filename.concat dir "state" in
  Unix.mkdir state_dir 0o700;
  let history_path = Filename.concat state_dir "prompt-history.jsonl" in
  let line1 =
    {|{"text":"one","files":[{"uri":"file:///tmp/a.txt","name":"a.txt","futureFile":1,"mention":{"start":0,"end":6,"text":"@a.txt","futureMention":2}}],"agents":[{"name":"build","futureAgent":3}],"pasted":[{"text":"p","source":{"start":0,"end":1,"text":"[Pasted]","futureSource":4},"futurePasted":5}],"futureTop":{"deep":[true]}}|}
  in
  let line2 =
    {|{"text":"two","files":null,"pasted":[],"mode":"weird","futureTop2":6}|}
  in
  let line3 =
    {|{"text":"three","files":[{"uri":"file:///server/x.png"}],"pasted":[]}|}
  in
  write_file history_path (line1 ^ "\n" ^ line2 ^ "\n" ^ line3 ^ "\n");
  let entries = Prompt_attach.load_history state_dir in
  check "history loads 3" (List.length entries = 3);
  let rewritten = read_file history_path in
  check "history rewrite verbatim line1"
    (contains rewritten (line1 ^ "\n"));
  check "history rewrite drops null files, keeps unknown+mode"
    (contains rewritten
       {|{"text":"two","pasted":[],"mode":"weird","futureTop2":6}|});
  check "history rewrite server file gains server empty"
    (contains rewritten
       {|{"uri":"file:///server/x.png","server":""}|});
  (* Edited entry: known shape regenerates, unknown merges. *)
  let edited =
    match entries with
    | first :: _ -> { first with Tui_input.text = "one edited" }
    | [] -> failwith "par725: no entries"
  in
  let edited_json = Json.to_string (Prompt_attach.entry_to_json edited) in
  check "edited text lands" (contains edited_json {|"text":"one edited"|});
  check "edited keeps top unknown"
    (contains edited_json {|"futureTop":{"deep":[true]}|});
  check "edited keeps file unknown"
    (contains edited_json {|"futureFile":1|});
  check "edited keeps mention unknown"
    (contains edited_json {|"futureMention":2|});
  check "edited keeps agent unknown"
    (contains edited_json {|"futureAgent":3|});
  check "edited keeps pasted unknown"
    (contains edited_json {|"futurePasted":5|});
  check "edited keeps source unknown"
    (contains edited_json {|"futureSource":4|});
  (* Trim rewrite: appending past the cap rewrites retained
     entries, unknown fields included. *)
  let many =
    List.init 50 (fun i ->
        match
          Prompt_attach.entry_of_json
            (match
               Json.parse
                 (Printf.sprintf
                    {|{"text":"m%d","pasted":[],"future":%d}|} i i)
             with
             | Ok json -> json
             | Error _ -> failwith "par725: parse")
        with
        | Some entry -> entry
        | None -> failwith "par725: entry")
  in
  let fresh =
    {
      Tui_input.text = "newest";
      mode = Tui_input.Normal;
      pasted = [];
      mentions = [];
      files = [];
      raw = None;
    }
  in
  let trimmed = Prompt_attach.append_history state_dir many fresh in
  check "trim keeps cap" (List.length trimmed = 50);
  let rewritten = read_file history_path in
  check "trim rewrite keeps unknown"
    (contains rewritten {|{"text":"m1","pasted":[],"future":1}|});
  check "trim rewrite dropped oldest"
    (not (contains rewritten {|"text":"m0"|}));
  check "trim rewrite has newest" (contains rewritten {|"text":"newest"|});

  (* --- prompt restore media blob --- *)
  let blob_dir = Filename.concat dir "blobs" in
  Unix.mkdir blob_dir 0o700;
  let hash = String.make 64 'b' in
  let missing_hash = String.make 64 'c' in
  write_file (Filename.concat blob_dir hash) "PNGDATA";
  let media_message =
    Message.user
      ~files:
        [
          Message.Object
            [
              ("mime", Message.String "image/png");
              ( "source",
                Message.Object [ ("type", Message.String "inline") ] );
              ("uri", Message.String ("media:" ^ hash));
              ("name", Message.String "a.png");
              ( "mention",
                Message.Object
                  [
                    ("start", Message.Int 0);
                    ("end", Message.Int 9);
                    ("text", Message.String "[Image 1]");
                  ] );
            ];
          Message.Object
            [
              ("mime", Message.String "image/png");
              ( "source",
                Message.Object [ ("type", Message.String "inline") ] );
              ("uri", Message.String ("media:" ^ missing_hash));
              ("name", Message.String "gone.png");
            ];
        ]
      "[Image 1] look"
  in
  check "missing media named"
    (Prompt_attach.restored_media_missing ~blob_dir media_message
     = [ missing_hash ]);
  check "missing warning singular"
    (Prompt_attach.missing_media_warning 1
     = Some
         "An image in this message is no longer stored, so it can't \
          be restored");
  check "missing warning plural"
    (Prompt_attach.missing_media_warning 2
     = Some
         "2 images in this message are no longer stored, so they \
          can't be restored");
  (match Prompt_attach.restored_prompt_entry ~blob_dir media_message with
   | None -> failwith "par725: restore returned none"
   | Some entry ->
       check "restore keeps one file" (List.length entry.files = 1);
       (match entry.files with
        | [ file ] ->
            check "restore reads blob back as data uri"
              (file.uri
               = "data:image/png;base64,"
                 ^ Prompt_attach.base64 "PNGDATA");
            check "restore keeps name" (file.name = Some "a.png");
            check "restore keeps mention label"
              (file.label = "[Image 1]")
        | _ -> failwith "par725: restore files shape");
       (* Resubmitting the restored prompt sends bytes, not a
          media: ref admission would refuse. *)
       (match Prompt_attach.files_json entry.files with
        | Some [ Message.Object fields ] -> (
            match List.assoc_opt "uri" fields with
            | Some (Message.String uri) ->
                check "resubmit uri is data"
                  (String.length uri > 5
                   && String.sub uri 0 5 = "data:")
            | _ -> failwith "par725: resubmit uri shape")
        | _ -> failwith "par725: resubmit files shape"));
  (* A media ref with no recorded mime defaults like codec.ts. *)
  let bare =
    Message.user
      ~files:
        [
          Message.Object
            [ ("uri", Message.String ("media:" ^ hash)) ];
        ]
      "x"
  in
  (match Prompt_attach.restored_prompt_entry ~blob_dir bare with
   | Some entry -> (
       match entry.files with
       | [ file ] ->
           check "restore default mime"
             (contains file.uri "data:application/octet-stream;base64,")
       | _ -> failwith "par725: bare restore shape")
   | None -> failwith "par725: bare restore none");
  print_endline "par725 ok"
