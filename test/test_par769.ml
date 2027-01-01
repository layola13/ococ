(* par769: serve vcs.branch.list limit default/clamp and hg
   branch list.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/vcs.ts vcs.branch.list passes
   limit: Math.min(ctx.query.limit ?? 50, 100) -- an omitted limit
   defaults to 50 and any larger limit clamps to 100. Core git
   branches (plugin/vcs/git.ts) trims/lowercases search, filters
   by substring, then slices to that limit, so search applies
   before the cap. The hg adapter (plugin/vcs/hg.ts) branches
   returns [] unconditionally. Query decode (PositiveInt limit,
   scalar search/limit) is already pinned by
   test_serve_vcsbranch_query.
   The true gap: ococ vcs_branches applied no default and no
   clamp (omitted limit returned every branch, limit=1000
   returned up to 1000), and listed hg branches the original
   never returns. Failures are collected so the red count
   shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let run cmd =
  let code = Sys.command cmd in
  if code <> 0 then failwith (Printf.sprintf "command failed (%d): %s" code cmd)

let write_file path content =
  let oc = open_out path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

let () =
  let root = Filename.temp_file "par769root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let repo = Filename.concat root "repo" in
  Unix.mkdir repo 0o755;
  run
    (Printf.sprintf
       "cd %s && git init -q -b main && git -c user.email=a@b \
        -c user.name=a commit -q --allow-empty -m x"
       (Filename.quote repo));
  let sha =
    String.trim (read_file (Filename.concat repo ".git/refs/heads/main"))
  in
  (* 120 extra branches as loose refs: b001..b120, plus main. *)
  for i = 1 to 120 do
    write_file
      (Filename.concat repo (Printf.sprintf ".git/refs/heads/b%03d" i))
      (sha ^ "\n")
  done;
  Server_gap.default_state.Server_gap.directory <- repo;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:repo ~project_id:"proj_769"
      ~version:"2.6.6" store
  in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let branches query =
    let r = call ("/api/vcs/branch" ^ query) in
    check
      (Printf.sprintf "status 200 for %s (got %d)" query r.status)
      (r.status = 200);
    match Json.parse r.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array items) -> List.filter_map Json.as_string items
        | _ -> [])
    | Error _ -> []
  in
  let expect name query count first last =
    let names = branches query in
    check
      (Printf.sprintf "%s count (want %d got %d)" name count
         (List.length names))
      (List.length names = count);
    if count > 0 then begin
      check
        (Printf.sprintf "%s first (want %s got %s)" name first
           (match names with n :: _ -> n | [] -> "<none>"))
        (match names with n :: _ -> n = first | [] -> false);
      check
        (Printf.sprintf "%s last (want %s got %s)" name last
           (match List.rev names with n :: _ -> n | [] -> "<none>"))
        (match List.rev names with n :: _ -> n = last | [] -> false)
    end
  in
  (* Omitted limit defaults to 50. *)
  expect "default limit" "" 50 "b001" "b050";
  expect "limit 1" "?limit=1" 1 "b001" "b001";
  expect "limit 10" "?limit=10" 10 "b001" "b010";
  expect "limit 49" "?limit=49" 49 "b001" "b049";
  expect "limit 50" "?limit=50" 50 "b001" "b050";
  expect "limit 51" "?limit=51" 51 "b001" "b051";
  expect "limit 100" "?limit=100" 100 "b001" "b100";
  (* Anything above 100 clamps to 100. *)
  expect "limit 101 clamps" "?limit=101" 100 "b001" "b100";
  expect "limit 1000 clamps" "?limit=1000" 100 "b001" "b100";
  (* Search filters before the cap: b11 matches b110..b119. *)
  expect "search b11" "?search=b11" 10 "b110" "b119";
  expect "search b11 limit 3" "?search=b11&limit=3" 3 "b110" "b112";
  expect "search trim/case" "?search=%20B11%20" 10 "b110" "b119";
  expect "search main" "?search=main" 1 "main" "main";
  expect "search none" "?search=zzz" 0 "" "";
  (* hg locations list no branches (original hg adapter). *)
  let hgdir = Filename.concat root "hg" in
  Unix.mkdir hgdir 0o755;
  Unix.mkdir (Filename.concat hgdir ".hg") 0o755;
  Server_gap.default_state.Server_gap.directory <- hgdir;
  let hg_ctx =
    Server_handlers.make_context ~directory:hgdir ~project_id:"proj_769"
      ~version:"2.6.6" store
  in
  let r =
    let request =
      match
        Http_server.parse_request
          "GET /api/vcs/branch HTTP/1.1\r\nhost: localhost\r\n\
           content-length: 0\r\n\r\n"
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler hg_ctx) request
  in
  check
    (Printf.sprintf "hg empty (got %d %s)" r.status r.body)
    (r.status = 200
     &&
     match Json.parse r.body with
     | Ok json -> Json.find "data" json = Some (Json.Array [])
     | Error _ -> false);
  if !failures <> [] then begin
    Printf.eprintf "test_par769: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par769 ok (%d checks)\n" !total
