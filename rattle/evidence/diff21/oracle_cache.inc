let cache_fix = "/tmp/xhj_rattle21_fix"

let cache_ref remote host segments : Repository.reference =
  { host;
    path = String.concat "/" segments;
    segments;
    repo = List.nth segments (List.length segments - 1);
    remote;
    label = host ^ "/" ^ String.concat "/" segments;
    protocol = None }

let cache_read path =
  try
    let ic = open_in_bin path in
    let s = really_input_string ic (in_channel_length ic) in
    close_in ic;
    hex s
  with _ -> "-"

let cache_run () =
  Printf.printf "day-ms %.0f\n" Repository_cache.day_ms;
  List.iter
    (fun e -> p "errmsg" (Repository_cache.error_message e))
    [ Repository_cache.Invalid_branch "ib";
      Repository_cache.Clone_failed "cf";
      Repository_cache.Fetch_failed "ff" ];
  let kv = ref [] in
  let kv_log = ref [] in
  let kv_get key =
    kv_log := ("get " ^ hex key) :: !kv_log;
    List.assoc_opt key !kv
  in
  let kv_set key value =
    kv_log := ("set " ^ hex key ^ " " ^ hex (Json.to_string value)) :: !kv_log;
    kv := (key, value) :: List.remove_assoc key !kv
  in
  let now = ref 1_000_000. in
  let repos = cache_fix ^ "/repos" in
  let origin = cache_fix ^ "/origin" in
  let reference = cache_ref origin "example.com" [ "a"; "b" ] in
  let local = repos ^ "/example.com/a/b" in
  let step label ?branch ?(refresh = Repository_cache.Daily) reference =
    kv_log := [];
    let result =
      Repository_cache.ensure ~repos ~kv_get ~kv_set ?branch ~refresh
        ~now_ms:(fun () -> !now) reference
    in
    (match result with
     | Ok (r : Repository_cache.result) ->
         Printf.printf "%s ok %s %s content=%s\n" label
           (match r.status with
            | Repository_cache.Cloned -> "cloned"
            | Repository_cache.Refreshed -> "refreshed"
            | Repository_cache.Cached -> "cached")
           (hex r.local_path)
           (cache_read (r.local_path ^ "/f.txt"))
     | Error e ->
         let kind =
           match e with
           | Repository_cache.Invalid_branch _ -> "invalid-branch"
           | Repository_cache.Clone_failed _ -> "clone-failed"
           | Repository_cache.Fetch_failed _ -> "fetch-failed"
         in
         Printf.printf "%s err %s %s\n" label kind
           (hex (Repository_cache.error_message e)));
    List.iter (fun line -> Printf.printf "%s kv %s\n" label line)
      (List.rev !kv_log)
  in
  step "c-invalid" ~branch:"-x" reference;
  Printf.printf "c-invalid exists=%b\n" (Sys.file_exists local);
  step "c-clone" reference;
  now := 1_001_000.;
  step "c-cached" reference;
  now := 1_000_000. +. Repository_cache.day_ms;
  step "c-due-exact" reference;
  now := !now +. Repository_cache.day_ms -. 1.;
  step "c-notdue" reference;
  step "c-never" ~refresh:Repository_cache.Never reference;
  now := 2_000_000.;
  step "c-forced" ~refresh:Repository_cache.Forced reference;
  (* branch checkout in its own directory *)
  step "c-branch" ~branch:"feature/x" reference;
  step "c-branch-cached" ~branch:"feature/x" reference;
  (* kv shapes: legacy refreshedAt / wrong types / future *)
  let key = "repository-cache:" ^ local in
  let set_kv value = kv := (key, value) :: List.remove_assoc key !kv in
  now := 10_000_000.;
  set_kv (Json.Object [ ("refreshedAt", Json.Number "0") ]);
  step "c-legacy" reference;
  set_kv (Json.Object [ ("attemptedAt", Json.String "0") ]);
  step "c-kv-string" reference;
  set_kv (Json.Object [ ("attemptedAt", Json.Number "abc") ]);
  step "c-kv-nan-text" reference;
  set_kv (Json.Object [ ("attemptedAt", Json.Number "1e3") ]);
  step "c-kv-exp" reference;
  set_kv (Json.Object [ ("attemptedAt", Json.Number "99999999999") ]);
  step "c-kv-future" reference;
  set_kv (Json.String "junk");
  step "c-kv-nonobject" reference;
  (* record_attempt rounding *)
  now := 1_234_567.5;
  step "c-round-half" ~refresh:Repository_cache.Forced reference;
  now := 1_234_568.5;
  step "c-round-half2" ~refresh:Repository_cache.Forced reference;
  (* mismatched origin reclones *)
  let other = cache_ref (cache_fix ^ "/other") "example.com" [ "a"; "b" ] in
  now := 20_000_000.;
  step "c-mismatch" other;
  step "c-mismatch-back" reference;
  (* clone failure: missing remote, fresh path *)
  let missing =
    cache_ref (cache_fix ^ "/nope") "example.com" [ "x"; "y" ]
  in
  step "c-clone-fail" missing;
  Printf.printf "c-clone-fail exists=%b parent=%b\n"
    (Sys.file_exists (repos ^ "/example.com/x/y"))
    (Sys.file_exists (repos ^ "/example.com/x"));
  (* clone failure over an existing non-git tree *)
  let stale = repos ^ "/example.com/s/t" in
  ignore (Sys.command ("mkdir -p " ^ stale ^ "/sub"));
  let oc = open_out_bin (stale ^ "/sub/keep.txt") in
  output_string oc "keep";
  close_out oc;
  let missing2 =
    cache_ref (cache_fix ^ "/nope") "example.com" [ "s"; "t" ]
  in
  step "c-clone-fail-stale" missing2;
  Printf.printf "c-clone-fail-stale exists=%b\n" (Sys.file_exists stale);
  (* .git file garbage: not ours, reclone *)
  let gitfile = repos ^ "/example.com/g/h" in
  ignore (Sys.command ("mkdir -p " ^ gitfile));
  let oc = open_out_bin (gitfile ^ "/.git") in
  output_string oc "gitdir: /nowhere\n";
  close_out oc;
  let gf = cache_ref origin "example.com" [ "g"; "h" ] in
  step "c-gitfile" gf;
  (* fetch failure: origin renamed away, attempt recorded first *)
  Unix.rename origin (origin ^ "-away");
  now := 30_000_000.;
  step "c-fetch-fail" ~refresh:Repository_cache.Forced reference;
  Unix.rename (origin ^ "-away") origin;
  step "c-fetch-back" ~refresh:Repository_cache.Forced reference;
  (* reset failure: origin/HEAD dangling *)
  ignore
    (Sys.command
       ("git -C " ^ local
       ^ " symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone"));
  step "c-reset-fail" ~refresh:Repository_cache.Forced reference;
  ignore
    (Sys.command
       ("git -C " ^ local
       ^ " symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main"));
  step "c-reset-back" ~refresh:Repository_cache.Forced reference;
  (* branch that does not exist: clone --branch fails *)
  step "c-branch-missing" ~branch:"nope" reference
