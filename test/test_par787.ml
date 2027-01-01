(* par787: serve experimental.job.list creation order strip.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): handlers/job.ts list answers
   SessionBackground.list over Job.backgroundJobs, which is
   core job/list.ts read: durable rows orderBy
   asc(time_created), asc(notification_id), then live-only
   backgrounded jobs in registry (Map) insertion order --
   one creation-ordered list across every Job.Kind, and
   SessionBackground.list only filters it. The gap: ococ
   concatenates three registries by kind (Background_jobs,
   then codemode snapshots folded out of a Hashtbl, then the
   cli subagent items likewise Hashtbl-folded), so a subagent
   or codemode job started before a shell job still lists
   after it, and same-kind subagent/codemode order is hash
   order, not creation order. Every listed shape carries
   time.started (the row time_created / live started_at), so
   the merged list stable-sorts by it; equal stamps keep
   registry order (the notification_id tiebreak is not on
   the wire). Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par787" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Background_jobs.clear ();
  (* A shell job started now: the newest of the list. *)
  ignore
    (Background_jobs.register ~session_id:"ses_787"
       ~kind:Background_jobs.Shell ~id:"job_shell787"
       ~command:"sleep 100" ());
  (* Subagent items as the cli hook feeds them: Hashtbl order,
     started stamps out of order, all older than the shell. *)
  let subagent id started =
    Json.Object
      [
        ("kind", Json.String "subagent");
        ("id", Json.String id);
        ("sessionID", Json.String "ses_787");
        ("status", Json.String "running");
        ( "time",
          Json.Object
            [ ("started", Json.Number (string_of_int started)) ] );
        ("childSessionID", Json.String id);
      ]
  in
  Server_gap.extra_job_items :=
    (fun () ->
      [
        subagent "job_sub_c787" 3000;
        subagent "job_sub_a787" 1000;
        subagent "job_sub_b787" 2000;
      ]);
  let state = Server_gap.make_state ~directory:root () in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let ids resp =
    match Json.parse resp.Http_server.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array jobs) ->
            List.filter_map
              (fun job ->
                match Json.find "id" job with
                | Some (Json.String id) -> Some id
                | _ -> None)
              jobs
        | _ -> [])
    | Error _ -> []
  in
  let resp = call "/api/experimental/job" in
  check "list 200" (resp.status = 200);
  check "creation order across kinds"
    (ids resp
    = [ "job_sub_a787"; "job_sub_b787"; "job_sub_c787"; "job_shell787" ]);
  (* Filters keep the order of the survivors. *)
  let resp = call "/api/experimental/job?kind=subagent" in
  check "kind filter order"
    (ids resp = [ "job_sub_a787"; "job_sub_b787"; "job_sub_c787" ]);
  let resp = call "/api/experimental/job?kind=shell" in
  check "shell filter" (ids resp = [ "job_shell787" ]);
  let resp = call "/api/experimental/job?sessionID=ses_787" in
  check "session filter order"
    (ids resp
    = [ "job_sub_a787"; "job_sub_b787"; "job_sub_c787"; "job_shell787" ]);
  let resp = call "/api/experimental/job?status=running" in
  check "status filter keeps all four" (List.length (ids resp) = 4);
  (* Equal stamps: stable, registry order survives. *)
  Server_gap.extra_job_items :=
    (fun () -> [ subagent "job_sub_x787" 5000; subagent "job_sub_y787" 5000 ]);
  let resp = call "/api/experimental/job?kind=subagent" in
  check "equal stamps stable"
    (ids resp = [ "job_sub_x787"; "job_sub_y787" ]);
  Server_gap.extra_job_items := (fun () -> []);
  Background_jobs.clear ();
  if !failures <> [] then begin
    Printf.eprintf "test_par787: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par787 ok (%d checks)\n" !total
