let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b
let p label s = Printf.printf "%s %s\n" label (hex s)
let repo_show label = function
  | None -> Printf.printf "%s None\n" label
  | Some (r : Repository.reference) ->
      Printf.printf "%s host=%s path=%s seg=%s repo=%s remote=%s label=%s proto=%s remote?=%b file?=%b id=%s\n"
        label (hex r.host) (hex r.path)
        (String.concat "," (List.map hex r.segments))
        (hex r.repo) (hex r.remote) (hex r.label)
        (match r.protocol with None -> "-" | Some s -> hex s)
        (Repository.is_remote r) (Repository.is_file r)
        (hex (Repository.cache_identity r))

let repo_run () =
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  let inputs =
    [ ""; "   "; "owner/repo"; "owner/repo.git"; " owner / repo ";
      "github:owner/repo"; "github:owner"; "github:a/b/c";
      "github:ow ner/repo"; "github:owner/re po"; "git+owner/repo";
      "owner/repo#frag"; "owner/repo/"; "owner/repo///"; "owner";
      "a/b/c"; "github.com/owner/repo"; "example.com/a/b/c";
      "localhost/a/b"; "example.com:8080/a/b"; "-bad.com/a/b";
      "exa mple.com/a/b"; "example.com/../b"; "example.com/./b";
      "example.com/a:b"; "example.com/a\\b"; "EXAMPLE.COM/Owner/Repo";
      "git@github.com:owner/repo.git"; "git@example.com:a/b/c";
      "example.com:a/b"; "user@host.xz:path/to/repo.git/";
      "a/b:c/d"; ":a/b"; "host:"; "ho st:a/b"; "@host:a/b";
      "https://github.com/owner/repo"; "https://github.com/owner/repo.git";
      "https://example.com/a/b"; "http://user:pass@example.com/a/b.git";
      "ssh://git@example.com/a/b"; "git://example.com/a/b";
      "https://EXAMPLE.com/A/B"; "https://example.com";
      "https://example.com/"; "https://example.com/a";
      "https://exa%6dple.com/a%20b/c%2Fd"; "https://example.com/%2e%2e/b";
      "file:///tmp/repo"; "file://host/tmp/repo"; "file:relative/path";
      "file:/"; "file://"; "file:///C:/repos/x.git";
      "file:///tmp/a%20b/c%5Cd"; "FILE:///tmp/repo";
      "ftp://example.com/a/b"; "https://github.com/owner/repo#x";
      "git+https://example.com/a/b"; "owner/repo.git.git";
      ".git"; "a/.git"; "github:.git/x"; "github:x/.git";
      "https://github.com/a/b/c"; "https://github.com/a";
      "owner//repo"; "//owner/repo"; "owner/repo/.git" ]
  in
  List.iteri
    (fun i input ->
      repo_show (Printf.sprintf "parse%d" i) (Repository.parse input))
    inputs;
  (* github base env variants *)
  List.iteri
    (fun i base ->
      Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" base;
      repo_show (Printf.sprintf "ghbase%d" i)
        (Repository.parse "owner/repo");
      repo_show (Printf.sprintf "ghbase-url%d" i)
        (Repository.parse "https://github.com/owner/repo"))
    [ "https://mirror.example/gh"; "https://mirror.example/gh/"; "x" ];
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  (* parse_remote errors *)
  List.iteri
    (fun i input ->
      match
        (try Ok (Repository.parse_remote input)
         with
         | Repository.Invalid_reference (a, b) ->
             Error ("invalid", a, b)
         | Repository.Unsupported_local (a, b) ->
             Error ("local", a, b))
      with
      | Ok r -> repo_show (Printf.sprintf "remote%d" i) (Some r)
      | Error (kind, a, b) ->
          Printf.printf "remote%d %s %s %s\n" i kind (hex a) (hex b))
    [ "owner/repo"; "file:///tmp/x"; "nope"; ""; "a/b/c" ];
  (* validate_branch *)
  List.iteri
    (fun i branch ->
      match
        (try
           Repository.validate_branch branch;
           Ok ()
         with Repository.Invalid_branch (a, b) -> Error (a, b))
      with
      | Ok () -> Printf.printf "branch%d ok\n" i
      | Error (a, b) ->
          Printf.printf "branch%d err %s %s\n" i (hex a) (hex b))
    [ "main"; "feature/x-1.2_y"; ""; "-x"; "a..b"; "a b"; "a:b";
      "a\\b"; "a~b"; "."; ".."; "a."; "/a"; "a/"; "a//b";
      "caf\xc3\xa9"; "a\x7fb" ];
  (* encode_uri_component: all bytes *)
  let all_bytes = String.init 256 Char.chr in
  p "encode-all" (Repository.encode_uri_component all_bytes);
  (* cache_path *)
  let refs =
    [ Repository.parse "owner/repo";
      Repository.parse "example.com:8080/a/b";
      Repository.parse "file:///tmp/repo" ]
  in
  List.iteri
    (fun i r ->
      match r with
      | None -> Printf.printf "cache%d None\n" i
      | Some r ->
          List.iteri
            (fun j branch ->
              p
                (Printf.sprintf "cache%d-%d" i j)
                (Repository.cache_path "/repos" r ?branch ()))
            [ None; Some ""; Some "main"; Some "feature/x y" ];
          p (Printf.sprintf "cache%d-root" i)
            (Repository.cache_path "" r ());
          p (Printf.sprintf "cache%d-slash" i)
            (Repository.cache_path "/repos/" r ()))
    refs;
  (* same *)
  let a = Repository.parse "owner/repo" in
  let b = Repository.parse "https://github.com/owner/repo.git" in
  let c = Repository.parse "owner/other" in
  let d = Repository.parse "example.com/owner/repo" in
  Printf.printf "same %b %b %b\n"
    (match (a, b) with Some x, Some y -> Repository.same x y | _ -> false)
    (match (a, c) with Some x, Some y -> Repository.same x y | _ -> false)
    (match (a, d) with Some x, Some y -> Repository.same x y | _ -> false)
let pkg_auth = function
  | Provider_packages.Api_key -> "api-key"
  | Provider_packages.Auth_token -> "auth-token"
  | Provider_packages.Access_token -> "access-token"
  | Provider_packages.Sigv4 -> "sigv4"

let pkg_run () =
  Printf.printf "pkg-table %d aliases %d all %d keyless %d\n"
    (List.length Provider_packages.table)
    (List.length Provider_packages.aliases)
    (List.length Provider_packages.all)
    (List.length Provider_packages.keyless_allowlist);
  List.iter
    (fun (name, (spec : Provider_packages.spec)) ->
      Printf.printf "pkg %s %s %s %s\n" (hex name) (hex spec.provider)
        (hex spec.api) (pkg_auth spec.auth))
    Provider_packages.table;
  List.iter
    (fun (name, target) ->
      Printf.printf "pkg-alias %s %s\n" (hex name) (hex target))
    Provider_packages.aliases;
  List.iter (fun name -> p "pkg-all" name) Provider_packages.all;
  List.iter (fun name -> p "pkg-keyless" name)
    Provider_packages.keyless_allowlist;
  List.iteri
    (fun i s ->
      Printf.printf "auth-of %d %s\n" i
        (pkg_auth (Provider_packages.auth_of_string s)))
    [ "auth-token"; "access-token"; "sigv4"; "api-key"; ""; "AUTH-TOKEN";
      "sigv4 " ];
  let specs =
    [ "@opencode/ai/providers/openai";
      "@opencode/ai/providers/openai-compatible-responses";
      "@opencode-ai/ai/providers/openai";
      "@opencode-ai/ai/providers/openai-compatible-responses";
      "@opencode/ai/providers/nope"; "@opencode/ai/"; "@opencode/ai";
      "@opencode-ai/ai/"; "@opencode-ai/ai"; ""; "openai";
      "@opencode/ai/providers/anthropic";
      "@opencode/ai/providers/google-vertex";
      "@opencode/ai/providers/google-vertex-messages";
      "@opencode/ai/providers/amazon-bedrock";
      "@opencode/ai/providers/azure/chat";
      "@opencode/ai/providers/azure";
      "@opencode/ai/providers/baseten/decisions";
      "@opencode/ai/providers/google/interactions";
      "@opencode/ai/providers/google/embeddings";
      "@opencode/ai/providers/openai-compatible/embeddings";
      "@opencode/ai/providers/openai-compatible";
      "@opencode/ai/providers/xai/videos";
      "@OPCODE/ai/providers/openai" ]
  in
  List.iteri
    (fun i s ->
      let got =
        match Provider_packages.get s with
        | None -> "-"
        | Some (spec : Provider_packages.spec) ->
            hex spec.provider ^ "/" ^ hex spec.api ^ "/"
            ^ pkg_auth spec.auth
      in
      Printf.printf
        "pkgq%d mem=%b get=%s pkgname=%s loadable=%b apikey=%b apikey-none=%b oauth=%s\n"
        i (Provider_packages.mem_all s) got
        (match Provider_packages.package_name s with
         | None -> "-"
         | Some n -> hex n)
        (Provider_packages.loadable s)
        (Provider_packages.uses_api_key_auth (Some s))
        (Provider_packages.uses_api_key_auth None)
        (hex (Provider_packages.oauth_token_key s)))
    specs;
  (* every table entry: loadable / api-key / oauth summary *)
  List.iter
    (fun (name, _) ->
      Printf.printf "pkgflags %s %b %b %s\n" (hex name)
        (Provider_packages.loadable name)
        (Provider_packages.uses_api_key_auth (Some name))
        (hex (Provider_packages.oauth_token_key name)))
    Provider_packages.table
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
let ref_local path description hidden : Reference.source =
  Reference.Local { path; description; hidden }

let ref_git repository branch description hidden : Reference.source =
  Reference.Git { repository; branch; description; hidden }

let ref_show_infos label infos =
  List.iter
    (fun (info : Reference.info) ->
      Printf.printf "%s info %s %s desc=%s hidden=%s src=%s\n" label
        (hex info.name) (hex info.path)
        (match info.description with None -> "-" | Some s -> hex s)
        (match info.hidden with
         | None -> "-"
         | Some b -> string_of_bool b)
        (hex (Json.to_string (Reference.source_to_json info.source))))
    infos;
  p (label ^ " infos-json") (Json.to_string (Reference.infos_to_json infos))

let ref_run () =
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  p "updated-event" Reference.updated_event;
  let sources =
    [ ("loc", ref_local "/tmp/x" (Some "d") (Some true));
      ("loc2", ref_local "rel" None None);
      ("gh", ref_git "owner/repo" None (Some "g") None);
      ("ghb", ref_git "owner/repo" (Some "feature/x") None (Some false));
      ("badbranch", ref_git "owner/repo" (Some "-x") None None);
      ("emptybranch", ref_git "owner/repo" (Some "") None None);
      ("file", ref_git "file:///tmp/repo" None None None);
      ("junk", ref_git "not a repo" None None None);
      ("host", ref_git "example.com/a/b" (Some "main") None None);
      ("dup", ref_local "/first" None None);
      ("dup", ref_local "/second" None None) ]
  in
  ref_show_infos "list" (Reference.list_of "/repos" sources);
  ref_show_infos "list-empty" (Reference.list_of "/repos" []);
  List.iteri
    (fun i source ->
      p
        (Printf.sprintf "src-json%d" i)
        (Json.to_string (Reference.source_to_json source)))
    [ ref_local "/p" None None;
      ref_local "/p" (Some "") (Some false);
      ref_git "o/r" None None None;
      ref_git "o/r" (Some "b") (Some "d") (Some true) ];
  p "infos-empty" (Json.to_string (Reference.infos_to_json []));
  (* service scenario *)
  let events = ref [] in
  let log s = events := s :: !events in
  let ensure_fail = ref false in
  let ensure (input : Reference.ensure_input) =
    log
      (Printf.sprintf "ensure %s branch=%s refresh=%s remote=%s"
         (hex input.reference.Repository.label)
         (match input.branch with None -> "-" | Some b -> hex b)
         (hex input.refresh)
         (hex input.reference.Repository.remote));
    if !ensure_fail then failwith "ensure boom"
  in
  let publish () = log "publish" in
  let timer = ref None in
  let schedule ms cb =
    log (Printf.sprintf "schedule %d" ms);
    timer := Some cb;
    fun () ->
      log "cancel";
      timer := None
  in
  let service =
    Reference.make_service ~repos:"/repos" ~ensure ~publish ~schedule
  in
  let dump label =
    List.iter (fun e -> Printf.printf "%s ev %s\n" label e)
      (List.rev !events);
    events := [];
    ref_show_infos label (Reference.list service)
  in
  dump "svc-init";
  Reference.transform service (fun editor ->
      editor.Reference.add "loc" (ref_local "/tmp/x" None None));
  dump "svc-local";
  Reference.transform service (fun editor ->
      editor.Reference.add "gh" (ref_git "owner/repo" None None None));
  dump "svc-git";
  Reference.transform service (fun editor ->
      editor.Reference.add "gh" (ref_git "owner/repo" (Some "dev") None None);
      editor.Reference.add "bad" (ref_git "junk" None None None));
  dump "svc-git-branch";
  (* no-op reload: projection unchanged, changes dedupes *)
  Reference.reload service;
  dump "svc-reload-noop";
  (* description-only change: infos_to_json ignores description,
     so changes projection is unchanged *)
  Reference.transform service (fun editor ->
      editor.Reference.add "loc" (ref_local "/tmp/x" (Some "new") None));
  dump "svc-desc-only";
  (* ensure failure is swallowed, publish still runs *)
  ensure_fail := true;
  Reference.transform service (fun editor ->
      editor.Reference.add "gh2" (ref_git "other/repo" None None None));
  dump "svc-ensure-fail";
  ensure_fail := false;
  (* fire the hourly timer *)
  (match !timer with
   | Some cb ->
       timer := None;
       cb ()
   | None -> log "no-timer");
  dump "svc-timer";
  (* remove all git sources: polling cancels *)
  Reference.transform service (fun editor ->
      editor.Reference.remove "gh";
      editor.Reference.remove "gh2";
      editor.Reference.remove "bad");
  dump "svc-remove-git";
  (* scoped transform + dispose *)
  let dispose =
    Reference.transform_scoped service (fun editor ->
        editor.Reference.add "scoped" (ref_git "scoped/repo" None None None))
  in
  dump "svc-scoped";
  dispose ();
  dump "svc-disposed";
  (* editor get/list through a transform *)
  Reference.transform service (fun editor ->
      log
        (Printf.sprintf "editor-list %s"
           (String.concat ","
              (List.map (fun (k, _) -> hex k) (editor.Reference.list ()))));
      log
        (Printf.sprintf "editor-get-loc %b editor-get-nope %b"
           (editor.Reference.get "loc" <> None)
           (editor.Reference.get "nope" <> None)))
let () = repo_run (); pkg_run (); cache_run (); ref_run ()
