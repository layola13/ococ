(* par774: serve experimental.location.scratch.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/location.ts makeScratch reads the
   no_project flag at the request location; disabled answers
   403 ForbiddenError "No project is disabled", enabled calls
   core/project.ts Project.scratch, which creates
   <global.data>/scratch/<randomUUID> recursively with mode
   0o700 and answers the bare Location.PublicRef
   {directory} (no data wrapper, no workspaceID); a creation
   failure maps to ServiceUnavailableError service "location".
   The true gap: ococ answered this route 404 empty in the
   payload-validation layer (a stale v2.5.1-binary probe locked
   by par198) and the handler behind it always forbade, so
   scratch locations could never be created even with
   no_project on.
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

let is_uuid4 text =
  String.length text = 36
  && List.for_all
       (fun i ->
         let c = text.[i] in
         if List.mem i [ 8; 13; 18; 23 ] then c = '-'
         else if i = 14 then c = '4'
         else if i = 19 then List.mem c [ '8'; '9'; 'a'; 'b' ]
         else
           (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
       (List.init 36 Fun.id)

let () =
  let dir = Filename.temp_file "par774" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  Server_gap.default_state.Server_gap.directory <- dir;
  Server_gap.default_state.Server_gap.project_id <- "proj_774";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_774"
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
  let set_flag enabled =
    Server_gap.set_flags Server_gap.default_state
      (Json.Object [ ("no_project", Json.Bool enabled) ])
  in
  let path = "/api/experimental/location/scratch" in
  let scratch_root = Filename.concat dir "scratch" in
  (* Flag off: 403 ForbiddenError, nothing created. *)
  set_flag false;
  let r = call "POST" path () in
  check
    (Printf.sprintf "flag off 403 (got %d %s)" r.status r.body)
    (r.status = 403
     && r.body
        = {|{"_tag":"ForbiddenError","message":"No project is disabled"}|});
  check "flag off creates nothing" (not (Sys.file_exists scratch_root));
  (* Flag on: 200 bare PublicRef, directory created 0o700. *)
  set_flag true;
  let directory_of body =
    match Json.parse body with
    | Ok (Json.Object [ ("directory", Json.String directory) ]) ->
        Some directory
    | _ -> None
  in
  let r = call "POST" path () in
  let first = directory_of r.body in
  check
    (Printf.sprintf "flag on 200 bare PublicRef (got %d %s)" r.status r.body)
    (r.status = 200 && first <> None);
  check "directory under data/scratch/<uuid4>"
    (match first with
     | Some directory ->
         Filename.dirname directory = scratch_root
         && is_uuid4 (Filename.basename directory)
     | None -> false);
  check "directory exists mode 0700"
    (match first with
     | Some directory -> (
         try
           let stat = Unix.stat directory in
           stat.Unix.st_kind = Unix.S_DIR
           && stat.Unix.st_perm land 0o777 = 0o700
         with Unix.Unix_error _ -> false)
     | None -> false);
  (* A second call ({} body tolerated like the original, which
     declares no payload) mints an independent directory. *)
  let r = call "POST" path ~body:"{}" () in
  let second = directory_of r.body in
  check "second scratch independent"
    (r.status = 200 && second <> None && second <> first
     && match second with
        | Some directory -> Sys.file_exists directory
        | None -> false);
  (* Wrong method still 404s; turning the flag back off forbids
     again without removing existing scratch dirs. *)
  let r = call "GET" path () in
  check "GET 404" (r.status = 404);
  set_flag false;
  let r = call "POST" path () in
  check "flag off again 403"
    (r.status = 403 && contains r.body "ForbiddenError"
     && match first with
        | Some directory -> Sys.file_exists directory
        | None -> false);
  if !failures <> [] then begin
    Printf.eprintf "test_par774: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par774 ok (%d checks)\n" !total
