(* serve experimental.session.import info nested-struct excess.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): the import payload info is PublicSessionInfo
   (protocol/src/groups/session.ts) = Session.Info fields
   (schema/src/session.ts) with location replaced by
   Location.PublicRef (schema/src/location.ts: Ref { directory,
   workspaceID? } minus workspaceID, so { directory } only).
   Session.Info nested Structs: fork { sessionID, boundary }
   with boundary SessionFork.Boundary { type: "before"|"through",
   messageID } (schema/src/session-fork.ts), model Model.Ref
   { id, providerID, variant? } (schema/src/model.ts), tokens
   TokenUsage.Info { input, output, reasoning, cache { read,
   write } } (schema/src/token-usage.ts), time { created,
   updated, busy?, idle?, viewed?, archived? }, revert
   Session.Revert { messageID, partID?, snapshot?, files? }
   with files Array(FileDiff.Info { file, patch, additions,
   deletions, status, more? }) (schema/src/session-revert.ts,
   file-diff.ts). metadata is a Record (schema/src/
   session-metadata.ts), so arbitrary keys inside it are legal.
   The payload top-level location is Location.PublicRef too.
   No onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside these
   nested Structs whatever their type. transfer.ts import
   (core/src/session/transfer.ts) creates the session at the
   payload location (info.location is not the destination) and
   carries only parentID/title/agent/model/metadata/permissions
   into the Created event plus cost/tokens/time/outcome onto
   the row: fork and revert are not carried by import at all,
   so neither their legal fields nor their excess survive.
   info.permissions excess is the separate serveq40 section and
   is not exercised here. Failures are collected so the
   red-probe count shows. *)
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

(* Excess markers and the not-carried fork/revert keys must not
   echo; legal nested fields must. *)
(* Export is pretty-printed, serve responses compact; squash
   whitespace so substring checks cover both. *)
let squash body =
  String.concat "" (String.split_on_char ' ' body)
  |> String.split_on_char '\n' |> String.concat ""
  |> String.split_on_char '\t' |> String.concat ""

let clean body =
  let body = squash body in
  not (contains body "EXCESS")
  && not (contains body "bogus")
  && not (contains body "workspaceID")
  && not (contains body "\"fork\"")
  && not (contains body "\"revert\"")

let legal_kept body =
  let body = squash body in
  contains body "\"variant\":\"v1\""
  && contains body "\"cache\":{\"read\":5,\"write\":2}"
  && contains body "\"outcome\":\"succeeded\""
  && contains body "\"idle\":1700000002000"
  && contains body "\"archived\":1700000005000"
  && contains body "q44title"
  && contains body "\"label\":\"meta-keep\""
  && contains body "\"any\":{\"nested\":[1,2]}"

let () =
  let dir = Filename.temp_file "serveq44" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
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
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  (* One info carrying excess of every JSON type inside every
     nested Struct (fork/boundary, model, tokens/cache, time,
     location, revert/files item), plus sibling-shape fields
     (model directory, tokens created, time input, location
     variant); metadata Record keys are legal. *)
  let info id location_directory =
    Printf.sprintf
      {|{"id":%S,"fork":{"sessionID":"ses_q44parent0000000000001","boundary":{"type":"through","messageID":"msg_q44boundary0000000001","bogus":"BOUNDARYEXCESS","num":42},"bogus":"FORKEXCESS","flag":true},"projectID":"global","agent":"build","model":{"id":"m1","providerID":"p1","variant":"v1","bogus":"MODELEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"directory":"/nope"},"cost":1.25,"tokens":{"input":11,"output":7,"reasoning":3,"cache":{"read":5,"write":2,"bogus":"CACHEEXCESS"},"bogus":"TOKENEXCESS","created":1},"outcome":"succeeded","time":{"created":1700000000000,"updated":1700000001000,"busy":1700000001500,"idle":1700000002000,"viewed":1700000002500,"archived":1700000005000,"bogus":"TIMEEXCESS","input":99},"title":"q44 title","location":{"directory":%S,"workspaceID":"ws_info","bogus":"LOCEXCESS","variant":"v9"},"metadata":{"keep":1,"label":"meta-keep","any":{"nested":[1,2]}},"revert":{"messageID":"msg_q44revert000000000001","partID":"part_1","snapshot":"snap_1","files":[{"file":"a.txt","patch":"@@","additions":1,"deletions":0,"status":"modified","bogus":"FILEEXCESS"}],"bogus":"REVERTEXCESS"}}|}
      id location_directory
  in
  (* Serve path: payload location is PublicRef too, so its
     workspaceID/bogus are excess; info.location is not the
     destination either. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (Printf.sprintf
           {|{"info":%s,"messages":[],"location":{"directory":%S,"workspaceID":"ws_payload","bogus":"PAYLOCEXCESS"}}|}
           (info "ses_q44serve00000000000001" "/work/elsewhere") dir)
      ()
  in
  check
    (Printf.sprintf "import info nested excess accepted (got %d %s)"
       r.status r.body)
    (r.status = 200);
  check
    (Printf.sprintf "import response info nested excess stripped (%s)"
       r.body)
    (clean r.body && legal_kept r.body);
  let g = call "GET" "/api/session/ses_q44serve00000000000001" () in
  check
    (Printf.sprintf "get info nested excess stripped (%d %s)" g.status
       g.body)
    (g.status = 200 && clean g.body && legal_kept g.body);
  let e =
    call "GET"
      "/api/experimental/session/ses_q44serve00000000000001/export" ()
  in
  check
    (Printf.sprintf "export info nested excess stripped (%d %s)" e.status
       e.body)
    (e.status = 200 && clean e.body && legal_kept e.body);
  (* Shared import boundary without an explicit directory
     (Session_cmd.import_into): the session location falls back
     to info.location, which decoded as PublicRef, so its
     workspaceID is excess and must not reach the row. *)
  let store2 = Session_store.create_store () in
  (match
     Session_cmd.import_into store2
       (Printf.sprintf {|{"info":%s,"messages":[]}|}
          (info "ses_q44direct0000000000001" dir))
   with
  | Ok (Session_cmd.Imported _) -> (
      (match Session_store.get store2 "ses_q44direct0000000000001" with
      | Some session ->
          check
            (Printf.sprintf
               "direct import info.location workspaceID not stored \
                (directory %s workspaceID %s)"
               session.Session.location.directory
               (Option.value session.Session.location.workspaceID
                  ~default:"<none>"))
            (session.Session.location.directory = dir
            && session.Session.location.workspaceID = None)
      | None -> check "direct import session present" false);
      match
        Session_cmd.export_by_id store2 ~project_id:"proj_1" ~directory:dir
          "ses_q44direct0000000000001"
      with
      | Ok exported ->
          check
            (Printf.sprintf
               "direct import info nested excess stripped (export %s)"
               exported)
            (clean exported && legal_kept exported)
      | Error message -> check ("direct import export: " ^ message) false)
  | Ok Session_cmd.Already_exists -> check "direct import already exists" false
  | Error message -> check ("direct import: " ^ message) false);
  (* CLI shape (explicit directory): the given directory wins
     and info.location workspaceID is not picked up. *)
  let store3 = Session_store.create_store () in
  (match
     Session_cmd.import_into ~directory:dir ~project_id:"proj_1" store3
       (Printf.sprintf {|{"info":%s,"messages":[]}|}
          (info "ses_q44cli0000000000000001" "/work/elsewhere"))
   with
  | Ok (Session_cmd.Imported _) -> (
      match Session_store.get store3 "ses_q44cli0000000000000001" with
      | Some session ->
          check
            (Printf.sprintf
               "cli import directory wins, workspaceID absent (%s %s)"
               session.Session.location.directory
               (Option.value session.Session.location.workspaceID
                  ~default:"<none>"))
            (session.Session.location.directory = dir
            && session.Session.location.workspaceID = None)
      | None -> check "cli import session present" false)
  | Ok Session_cmd.Already_exists -> check "cli import already exists" false
  | Error message -> check ("cli import: " ^ message) false);
  (* Stored-row preservation is not import: a session row that
     legitimately carries fork and revert still exports them
     verbatim, but export info is PublicSessionInfo, so its
     location is PublicRef and a stored workspaceID does not
     echo (par749). *)
  let store4 = Session_store.create_store () in
  let stored =
    Session.create
      ~fork:
        {
          Session.sessionID = "ses_q44parent0000000000001";
          boundary_type = "through";
          boundary_messageID = "msg_q44boundary0000000001";
        }
      ~location:{ Session.directory = dir; workspaceID = Some "ws_stored" }
      ~revert:
        {
          Session.messageID = "msg_q44revert000000000001";
          partID = None;
          snapshot = None;
          files =
            Some
              [
                Json.Object
                  [
                    ("file", Json.String "a.txt");
                    ("bogus", Json.String "ROWEXCESS");
                  ];
              ];
        }
      "ses_q44stored00000000000001"
  in
  ignore (Session_store.put store4 stored);
  (match
     Session_cmd.export_by_id store4 ~project_id:"proj_1" ~directory:dir
       "ses_q44stored00000000000001"
   with
  | Ok exported ->
      check
        (Printf.sprintf "stored row fork/revert kept, workspaceID stripped (%s)"
           exported)
        (not (contains exported "workspaceID")
        && contains exported "\"fork\""
        && contains exported "\"revert\""
        && contains exported "ROWEXCESS")
  | Error message -> check ("stored export: " ^ message) false);
  (* Decode failures still reject with nested excess present,
     and a rejected import leaves no session behind: time
     without updated is not a Session.Info. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (Printf.sprintf
           {|{"info":{"id":"ses_q44badtime000000000001","projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0,"bogus":1}},"time":{"created":1700000000000,"bogus":"TIMEEXCESS"},"location":{"directory":%S,"workspaceID":"ws_info"}},"messages":[]}|}
           dir)
      ()
  in
  check
    (Printf.sprintf "import info missing time.updated rejected (got %d %s)"
       r.status r.body)
    (r.status = 400);
  let g = call "GET" "/api/session/ses_q44badtime000000000001" () in
  check
    (Printf.sprintf "rejected import leaves no session (get %d %s)" g.status
       g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_import_info_nested_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf
      "test_serve_session_import_info_nested_excess ok (%d checks)\n" !total
