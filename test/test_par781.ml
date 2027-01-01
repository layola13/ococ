(* par781: serve websearch.providers dynamic registry strip.

   Original (read-only text, ~/workspace/opencode):
   core/src/websearch.ts providers() maps the registered
   providers to {id, name} and sorts by name.localeCompare
   (stable toSorted); handlers/websearch.ts serves that list.
   Registration is dynamic: plugin/provider/opencode.ts adds
   the hosted "opencode" provider only while the Console
   config selects it and a connection is active, the Claude
   Agent plugin adds "claude-agent" while connected, and
   config/plugin/policy.ts removes providers denied by
   websearch.use / integration policy. The gap: ococ seeded
   the serve collection once from the static five providers
   (providers_sorted, byte order), so hosted/Claude Agent
   never appeared on the wire, policy-denied providers stayed
   listed, websearch.query rejected the dynamic ids as
   not-found at its collection gate, and the list surface
   returned seed order verbatim instead of name order.
   Clone is 2.5.1-era text vs the 2.6.6 alignment target;
   shape is derived from that text, not a dual-serve capture.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par781" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Server_gap.default_state.Server_gap.directory <- root;
  Server_gap.default_state.Server_gap.project_id <- "proj_781";
  let row id name =
    Json.Object [ ("id", Json.String id); ("name", Json.String name) ]
  in
  (* Registration order deliberately not name order, with the
     dynamic rows appended after the static seed. *)
  Server_gap.seed Server_gap.default_state "websearch"
    [
      row "tavily" "Tavily";
      row "exa" "Exa";
      row "opencode" "OpenCode Web Search";
      row "claude-agent" "Claude Agent";
      row "parallel" "Parallel";
    ];
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_781"
      ~version:"2.6.6" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\n\
              content-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let ids body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array rows) ->
            List.filter_map
              (fun item ->
                match Json.find "id" item with
                | Some (Json.String id) -> Some id
                | _ -> None)
              rows
        | _ -> [])
    | Error _ -> []
  in
  let r = call "GET" "/api/websearch/provider" () in
  check "websearch.providers 200" (r.status = 200);
  check "websearch.providers name localeCompare order"
    (ids r.body
    = [ "claude-agent"; "exa"; "opencode"; "parallel"; "tavily" ]);
  (* Case ties: localeCompare puts lowercase before uppercase
     for otherwise-equal names, at the list surface and in
     the shared provider sort. *)
  Server_gap.seed Server_gap.default_state "websearch"
    [ row "upper" "Delta"; row "lower" "delta" ];
  let r = call "GET" "/api/websearch/provider" () in
  check "localeCompare lowercase-before-uppercase tie"
    (ids r.body = [ "lower"; "upper" ]);
  let sorted =
    Tool_hooks.Websearch.sort_providers
      [
        { Tool_hooks.Websearch.id = "upper"; name = "Delta"; env = "" };
        { Tool_hooks.Websearch.id = "lower"; name = "delta"; env = "" };
      ]
  in
  check "sort_providers localeCompare tie"
    (List.map (fun p -> p.Tool_hooks.Websearch.id) sorted
    = [ "lower"; "upper" ]);
  (* The dynamic registry composition: hosted and Claude Agent
     rows join only when offered, denied rows leave. *)
  let ids_of providers =
    List.map (fun p -> p.Tool_hooks.Websearch.id) providers
  in
  check "providers_for static only"
    (ids_of
       (Tool_hooks.Websearch.providers_for ~hosted:false
          ~claude_connected:false ~denied:(fun _ -> false))
    = [ "exa"; "firecrawl"; "parallel"; "tavily"; "tinyfish" ]);
  check "providers_for hosted+claude appended"
    (ids_of
       (Tool_hooks.Websearch.providers_for ~hosted:true
          ~claude_connected:true ~denied:(fun _ -> false))
    = [
        "exa";
        "firecrawl";
        "parallel";
        "tavily";
        "tinyfish";
        "opencode";
        "claude-agent";
      ]);
  check "providers_for denied removed"
    (ids_of
       (Tool_hooks.Websearch.providers_for ~hosted:true
          ~claude_connected:true
          ~denied:(fun id -> id = "exa" || id = "claude-agent"))
    = [ "firecrawl"; "parallel"; "tavily"; "tinyfish"; "opencode" ]);
  (* Query gate: a seeded dynamic id is known (executor absent
     here, so unavailable -- not provider-not-found); an
     unseeded id stays provider-not-found. *)
  Server_gap.seed Server_gap.default_state "websearch"
    [ row "claude-agent" "Claude Agent" ];
  let r =
    call "POST" "/api/websearch"
      ~body:{|{"query":"hi","providerID":"claude-agent"}|} ()
  in
  check "websearch.query dynamic id not provider-not-found"
    (r.status <> 400);
  let r =
    call "POST" "/api/websearch"
      ~body:{|{"query":"hi","providerID":"nope"}|} ()
  in
  check "websearch.query unknown id 400" (r.status = 400);
  if !failures <> [] then begin
    Printf.eprintf "test_par781: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter
      (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par781 ok (%d checks)\n" !total
