(* TUI real-data feeding, 1:1 opencode data sources:
   - DialogOpen: session.list {limit:50, order:desc, parentID:null,
     archived:false} + project sync (dialog-open.tsx); matched
     session id lookup exempt from child/archived filtering.
   - DialogPair: Promise.all([server.info(), server.pair()])
     (dialog-pair.tsx) over the in-process server handlers.
   - DialogUpdate: update-notification check against the updater
     release endpoint (services/updater.ts release()).
   - DialogExperiments: config.experimental in the TUI config,
     flag entries resolved through flagEnabled / env lock
     (dialog-experiments.tsx + config/flag.ts).
   - DialogStash: <state>/prompt-stash.jsonl, JSONL entries
     {prompt, timestamp}, capped at 50 (prompt/stash.tsx).
   - DialogShellOutput: shell.get + shell.output paging, 64KiB
     tail, 1s poll (dialog-shell-output.tsx).
   - DialogUsage: location usage limits; null (signed out) vs
     loaded limits vs loading (component/usage.tsx).
   Fetchers are injectable for tests; defaults hit the real store,
   files and HTTP endpoints. *)

(* Short-TTL cache for the git scans screens_of_env runs on every
   data refresh (diff files/lines/branches): the original reads
   reactive vcs stores computed off the render path, while a
   synchronous git diff + status + branch scan per dialog open
   blocked first paint for hundreds of ms. One second coalesces
   the startup refresh with the first dialog opens; explicit
   diff-source switches bypass the cache. *)
let git_cache_mutex = Mutex.create ()
let git_cache_cond = Condition.create ()
let git_cache : (string, float * Obj.t) Hashtbl.t = Hashtbl.create 8
let git_cache_inflight : (string, unit) Hashtbl.t = Hashtbl.create 8

(* In-flight coalescing: startup full build, the /diff lane and
   a surface refresh all ask for the same diff scan at once;
   computing it three times concurrently on a large repo
   tripled the walk and blew the untracked deadline's wall
   clock. Waiters share the first computation's result. *)
let git_cached key compute =
  let rec acquire () =
    Mutex.lock git_cache_mutex;
    let now = Unix.gettimeofday () in
    match Hashtbl.find_opt git_cache key with
    | Some (at, value) when now -. at < 1.0 ->
        Mutex.unlock git_cache_mutex;
        `Hit value
    | _ ->
        if Hashtbl.mem git_cache_inflight key then begin
          Condition.wait git_cache_cond git_cache_mutex;
          Mutex.unlock git_cache_mutex;
          acquire ()
        end
        else begin
          Hashtbl.replace git_cache_inflight key ();
          Mutex.unlock git_cache_mutex;
          `Compute
        end
  in
  match acquire () with
  | `Hit value -> Obj.obj value
  | `Compute ->
      let value =
        try compute ()
        with e ->
          Mutex.lock git_cache_mutex;
          Hashtbl.remove git_cache_inflight key;
          Condition.broadcast git_cache_cond;
          Mutex.unlock git_cache_mutex;
          raise e
      in
      Mutex.lock git_cache_mutex;
      if Hashtbl.length git_cache >= 64 then Hashtbl.clear git_cache;
      Hashtbl.replace git_cache key (Unix.gettimeofday (), Obj.repr value);
      Hashtbl.remove git_cache_inflight key;
      Condition.broadcast git_cache_cond;
      Mutex.unlock git_cache_mutex;
      value

(* ---------- DialogOpen ---------- *)

(* util/project.ts projectName over the stored project row:
   name, else canonical (worktree) basename. *)
type project_info = string -> (string option * string) option

let project_name_of ?project_info ~project_id ~directory () =
  match Option.bind project_info (fun lookup -> lookup project_id) with
  | Some (Some name, canonical) when name <> "" && canonical <> "/" ->
      (Some name, Some canonical)
  | Some (_, canonical) ->
      (* util/project.ts projectName: canonical "/" reads the
         fallback directory's basename even when a name is
         stored; an empty name falls to the canonical basename *)
      ( Some
          (if canonical = "/" then Filename.basename directory
           else Filename.basename canonical),
        Some canonical )
  | None -> (Some (Filename.basename directory), Some directory)

let open_sessions_of_store ?(directory = Sys.getcwd ()) ?current_id
    ?(tabs = []) ?(attention = []) ?project_info store =
  (* dialog-open.tsx session.list {limit:50, order:desc,
     parentID:null, archived:false} *)
  Session_store.list store ~parent:Session_store.Root ~archived:false
    ~limit:50 ()
  |> List.map (fun (session : Session.t) ->
         let directory =
           if session.location.directory = "" then directory
           else session.location.directory
         in
         let project_name, project_canonical =
           project_name_of ?project_info ~project_id:session.projectID
             ~directory ()
         in
         {
           Tui_screens.session_id = session.id;
           (* withTimestampedFallback(session), not a generic
              untitled label *)
           title = Session.with_timestamped_fallback session;
           directory;
           project_name;
           project_canonical;
           updated_ms = Int64.to_float session.time_updated;
           attention = List.mem session.id attention;
           running = Some session.id = current_id;
           in_tab = List.mem session.id tabs;
           parent_id = session.parentID;
           archived = false;
         })

(* project.sync(): the current project plus every distinct
   directory the recent sessions belong to; canonical dedupe and
   "/" exclusion happen in Tui_screens. *)
let open_projects_of ?project_info ~directory sessions =
  let dirs =
    directory
    :: List.map (fun (s : Tui_screens.open_session) -> s.directory) sessions
  in
  let seen = ref [] in
  dirs
  |> List.filter (fun dir ->
         if List.mem dir !seen then false
         else begin
           seen := dir :: !seen;
           true
         end)
  |> List.map (fun dir ->
         let project_id = Project_id.resolve dir in
         let name, canonical =
           match
             Option.bind project_info (fun lookup -> lookup project_id)
           with
           | Some (name, canonical) ->
               ( (match name with
                  | Some name when name <> "" -> Some name
                  | _ -> Some (Filename.basename canonical)),
                 canonical )
           | None ->
               (* no project row yet: canonical is still the main
                  checkout, not the (possibly linked-worktree or
                  subdirectory) session directory itself *)
               let canonical = Project_id.canonical dir in
               (Some (Filename.basename canonical), canonical)
         in
         {
           Tui_screens.project_id = Some project_id;
           canonical;
           name;
           vcs_git = Sys.file_exists (Filename.concat canonical ".git");
         })

let open_matched_id_of_filter store filter =
  (* parseSessionID + session.get; only an exact id match counts *)
  match Tui_screens.open_parse_session_id filter with
  | Some id -> (
      match Session_store.get store id with
      | Some session when session.id = id -> Some id
      | _ -> None)
  | None -> None

(* ---------- DialogPair ---------- *)

(* server.info urls + server.pair code/expires_in through the same
   handlers the HTTP server exposes; errors surface verbatim. *)
let pair_load_of ~urls ?(issue = fun () -> Server_gap.pair_issue Server_gap.default_state) () =
  let response = issue () in
  let body =
    match Json.parse response.Http_server.body with
    | Ok json -> json
    | Error _ -> Json.Null
  in
  let field name = Json.find name body in
  match (response.status, field "code", field "expires_in") with
  | 200, Some (Json.String code), Some (Json.Number raw) ->
      Tui_screens.Pair_loaded
        (Tui_screens.pair_info_of ~urls ~code
           ~expires_in:(int_of_float (float_of_string raw)))
  | _ ->
      let message =
        match field "message" with
        | Some (Json.String message) -> message
        | _ -> (
            match Json.find "error" body with
            | Some error -> (
                match Json.find "message" error with
                | Some (Json.String message) -> message
                | _ -> "Pairing is unavailable")
            | None -> "Pairing is unavailable")
      in
      Tui_screens.Pair_failed message

let server_urls ?hostname ~port () =
  Service.connection_urls
    (Printf.sprintf "http://%s:%d"
       (Option.value hostname ~default:"127.0.0.1") port)
    ?requested_hostname:hostname
    ~interfaces:(fun () -> []) ()

(* ---------- DialogUpdate ---------- *)

type update_check = {
  fetch : string -> (string, string) result;
  current : string;
  channel : string;
}

(* Update check fetch via Http_engine (sqrequest, curl fallback):
   -fsSL semantics = follow redirects, non-2xx is failure. The
   engine streams curl -i shape, so split the head off here. *)
let curl_fetch url =
  let curl_argv _config = [ "curl"; "-fsSL"; "--max-time"; "10"; url ] in
  match
    Http_engine.request ~method_:"GET" ~url ~headers:[] ~body:None
      ~redirects:20 ~curl_argv
      ~deadline:(Unix.gettimeofday () +. 10.0)
      ()
  with
  | Error _ -> Error "curl unavailable"
  | Ok collected -> (
      match collected.engine with
      | Sqrequest.Curl ->
          if collected.status = Unix.WEXITED 0 then Ok collected.raw
          else Error "update check failed"
      | Sqrequest.Sqrequest _ -> (
          match Http_engine.split_head collected.raw with
          | Some (status, _headers, body)
            when status >= 200 && status < 300 ->
              Ok body
          | _ -> Error "update check failed"))

(* updater release(): GET .../update/api/<channel>/cli/npm?current=
   returns {version, package?}; same version = current, newer =
   available, fetch/parse failure = check-failed wording. *)
let update_state_of_check check =
  (* services/updater.ts inspect: OPENCODE_DISABLE_AUTOUPDATE
     1/true skips the check entirely (no notification). *)
  if
    match Sys.getenv_opt "OPENCODE_DISABLE_AUTOUPDATE" with
    | Some value -> List.mem (String.lowercase_ascii value) [ "1"; "true" ]
    | None -> false
  then Tui_screens.Update_current
  else
  let url =
    Stats_debug.release_url ~channel:check.channel ~artifact:"cli"
      ~method_:None ~current:check.current ~brew_core:false
  in
  match check.fetch url with
  | Error message -> Tui_screens.Update_check_failed message
  | Ok body -> (
      match Json.parse body with
      | Ok json -> (
          match Json.find "version" json with
          | Some (Json.String latest) ->
              if
                Stats_debug.update_action ~current:check.current ~latest
                  Stats_debug.Policy_notify
                = Stats_debug.Action_notify
              then Tui_screens.Update_available_version latest
              else Tui_screens.Update_current
          | _ -> Tui_screens.Update_check_failed "Invalid update response")
      | Error _ -> Tui_screens.Update_check_failed "Invalid update response")

(* Updater check runs off the first frame (services/updater.ts
   inspect is async; the home slot appears when it lands). The
   first screens build spawns the fetch and reports current; a
   later refresh reads the landed state. *)
let update_cache : (string, Tui_screens.update_state) Hashtbl.t =
  Hashtbl.create 4

let update_cache_mutex = Mutex.create ()
let update_inflight : (string, unit) Hashtbl.t = Hashtbl.create 4

let update_state_async check =
  let key = check.channel ^ "\000" ^ check.current in
  Mutex.lock update_cache_mutex;
  let cached = Hashtbl.find_opt update_cache key in
  let spawn =
    cached = None && not (Hashtbl.mem update_inflight key)
  in
  if spawn then Hashtbl.replace update_inflight key ();
  Mutex.unlock update_cache_mutex;
  if spawn then
    ignore
      (Thread.create
         (fun () ->
           let state =
             try update_state_of_check check
             with _ -> Tui_screens.Update_current
           in
           Mutex.lock update_cache_mutex;
           Hashtbl.replace update_cache key state;
           Hashtbl.remove update_inflight key;
           Mutex.unlock update_cache_mutex)
         ());
  Option.value cached ~default:Tui_screens.Update_current

let update_pending () =
  Mutex.lock update_cache_mutex;
  let pending = Hashtbl.length update_inflight > 0 in
  Mutex.unlock update_cache_mutex;
  pending

(* ---------- DialogExperiments / TUI config ---------- *)

(* cli settings live in cli.json (v2); tui.json is only a
   one-time migration source when cli.json does not exist yet
   (load_config falls back to it). Reading tui.json directly
   ignored every setting the original had written to cli.json
   -- session.scrollbar included, so an enabled transcript
   scrollbar never rendered. *)
let tui_config_path (paths : Platform.Paths.t) =
  Filename.concat paths.config "cli.json"

let experiments_config_of config =
  match Tui_effects.get_path config [ "experimental" ] with
  | Some (Json.Object fields) ->
      List.filter_map
        (function
          | key, Json.Bool value -> Some (key, value) | _ -> None)
        fields
  | _ -> []

(* flagEnabled / flagState (config/flag.ts over core
   flag/resolve.ts): OPENCODE_FLAGS env wins (a Map, so the last
   entry for a key wins; "all" only counts when it resolves
   true), then config.experimental.<flag>, then
   experimental.all_flags: true, then the channel default
   (local/dev on). Opt-in-only flags skip both wildcards and
   the channel default; local-only flags stay off outside
   local/dev whatever env/config say. *)
let flag_opt_in_only =
  [ "todo"; "codemode_wait"; "env_secrets"; "model_speeds";
    "idle_compaction" ]

let flag_local_only = [ "opencode_api" ]

let flag_env_map ?(getenv = Sys.getenv_opt) () =
  match getenv "OPENCODE_FLAGS" with
  | None -> []
  | Some raw ->
      raw |> String.split_on_char ','
      |> List.map Fuzzy.trim_js
      |> List.filter (fun item -> item <> "")
      |> List.fold_left
           (fun map item ->
             let entry =
               if item.[0] = '-' then
                 (String.sub item 1 (String.length item - 1), false)
               else (item, true)
             in
             entry :: List.remove_assoc (fst entry) map)
           []

let flag_env_override ?getenv flag =
  let env = flag_env_map ?getenv () in
  match List.assoc_opt flag env with
  | Some _ as value -> value
  | None ->
      if
        List.assoc_opt "all" env = Some true
        && not (List.mem flag flag_opt_in_only)
      then Some true
      else None

(* flagState(...).source === "env" (config/flag.ts over
   flag/resolve.ts): a local-only flag outside local/dev resolves
   {enabled:false, source:"default"} whatever OPENCODE_FLAGS
   says, so env never locks it there; in local/dev an explicit
   entry (or "all", opencode_api not being opt-in-only) is env.
   Channel defaults to the release channel for callers that do
   not thread app.channel; the TUI wiring passes env.channel. *)
let flag_source_env ?getenv ?(channel = "latest") flag =
  let on_by_default = channel = "local" || channel = "dev" in
  if List.mem flag flag_local_only && not on_by_default then false
  else flag_env_override ?getenv flag <> None

let flag_enabled_of ?getenv ~config ~channel flag =
  let on_by_default = channel = "local" || channel = "dev" in
  if List.mem flag flag_local_only && not on_by_default then false
  else
    match flag_env_override ?getenv flag with
    | Some enabled -> enabled
    | None -> (
        let experimental = experiments_config_of config in
        match List.assoc_opt flag experimental with
        | Some value -> value
        | None ->
            if
              List.assoc_opt "all_flags" experimental = Some true
              && not (List.mem flag flag_opt_in_only)
            then true
            else
              (not (List.mem flag flag_opt_in_only)) && on_by_default)

(* config.update draft: experimental.<id> = next, persisted
   through the same update() path as settings (schema-invalid
   disk file refuses, excess fields stay in the file). *)
let save_experiment ~path config id next =
  Tui_effects.update_config ~path config (fun current ->
      Tui_effects.set_path current [ "experimental"; id ] (Json.Bool next))

(* ---------- DialogStash (prompt/stash.tsx) ---------- *)

let max_stash_entries = 50

let stash_path (paths : Platform.Paths.t) =
  Filename.concat paths.state "prompt-stash.jsonl"

let take_last_stash entries =
  let count = List.length entries in
  if count <= max_stash_entries then entries
  else List.filteri (fun i _ -> i >= count - max_stash_entries) entries

(* parsePromptInfo (prompt/history.tsx): text must be a string and
   pasted an array; every other field rides through untouched, and a
   server file (file: uri, no local path, no @ mention) gains
   server:"" when an older entry did not record its origin. Entries
   this replica wrote before pasted was recorded are accepted and
   normalized instead of dropped, so an upgrade does not lose them;
   the next update rewrites them in the original shape. *)
let normalize_stash_prompt prompt =
  match prompt with
  | Json.Object fields ->
      let fields =
        if List.mem_assoc "pasted" fields then fields
        else fields @ [ ("pasted", Json.Array []) ]
      in
      let fields =
        match List.assoc_opt "files" fields with
        | Some Json.Null ->
            (* parsePromptInfo: files is prompt.files?.map(...), so
               a null files reads back undefined and JSON.stringify
               omits the key on the next rewrite; every other null
               field rides through untouched *)
            List.filter (fun (key, _) -> key <> "files") fields
        | Some (Json.Array files) ->
            let files =
              List.map
                (fun file ->
                  let is_server_file =
                    match Json.find "uri" file with
                    | Some (Json.String uri) ->
                        String.length uri >= 5
                        && String.sub uri 0 5 = "file:"
                        (* !file.path: an empty path is no local path *)
                        && (match Json.find "path" file with
                           | None | Some Json.Null
                           | Some (Json.String "")
                           | Some (Json.Bool false) -> true
                           | Some (Json.Number raw) ->
                               float_of_string_opt raw = Some 0.
                           | Some _ -> false)
                        &&
                        (match Json.find "mention" file with
                         | Some mention -> (
                             match Json.find "text" mention with
                             | Some (Json.String text) ->
                                 not
                                   (String.length text > 0 && text.[0] = '@')
                             | _ -> true)
                         | None -> true)
                    | _ -> false
                  in
                  match file with
                  | Json.Object file_fields when is_server_file -> (
                      (* file.server ?? "": a recorded null origin
                         also becomes "" *)
                      match List.assoc_opt "server" file_fields with
                      | None ->
                          Json.Object
                            (file_fields @ [ ("server", Json.String "") ])
                      | Some Json.Null ->
                          Json.Object
                            (List.map
                               (fun (key, value) ->
                                 if key = "server" then
                                   (key, Json.String "")
                                 else (key, value))
                               file_fields)
                      | Some _ -> file)
                  | _ -> file)
                files
            in
            List.map
              (fun (key, value) ->
                if key = "files" then (key, Json.Array files) else (key, value))
              fields
        | _ -> fields
      in
      Json.Object fields
  | _ -> prompt

(* parsePromptStash: JSONL {prompt, timestamp}, invalid lines
   dropped, last 50 kept. stash_id is this replica's dialog value:
   timestamp + text hash + position, so duplicate entries stay
   individually selectable; removal itself matches by deep equality
   like the original. *)
let parse_stash text =
  text |> String.split_on_char '\n'
  |> List.filter (fun line -> line <> "")
  |> List.filter_map (fun line ->
         match Json.parse line with
         | Error _ -> None
         | Ok json -> (
             match (Json.find "prompt" json, Json.find "timestamp" json) with
             | Some (Json.Object _ as prompt), Some (Json.Number raw) -> (
                 match
                   ( Json.find "text" prompt,
                     Json.find "pasted" prompt,
                     float_of_string_opt raw )
                 with
                 | Some (Json.String text), pasted, Some timestamp_ms
                   when (match pasted with
                         | None | Some (Json.Array _) -> true
                         | _ -> false)
                        && Prompt_attach.prompt_files_well_formed prompt ->
                     Some (text, timestamp_ms, normalize_stash_prompt prompt)
                 | _ -> None)
             | _ -> None))
  |> take_last_stash
  |> List.mapi (fun index (text, timestamp_ms, prompt) ->
         {
           Tui_screens.stash_id =
             Printf.sprintf "stash-%s-%d-%d"
               (Json.js_number_text timestamp_ms)
               (Hashtbl.hash text) index;
           text;
           timestamp_ms;
           prompt;
         })

let serialize_stash entries =
  entries
  |> List.map (fun (entry : Tui_screens.stash_entry) ->
         Json.to_string
           (Json.Object
              [
                ("prompt", entry.prompt);
                ( "timestamp",
                  (* JSON.stringify: a non-finite number (a 1e999
                     timestamp read back) serializes as null *)
                  if Float.is_finite entry.timestamp_ms then
                    Json.Number (Json.js_number_text entry.timestamp_ms)
                  else Json.Null );
              ])
         ^ "\n")
  |> String.concat ""

(* stash.tsx compares entries with Node isDeepStrictEqual (the
   signal equals and remove's findLastIndex): unlike [Json.equal]'s
   float equality, -0 and 0 are different values, in the timestamp
   and in any number inside the prompt. Another terminal rewriting
   the file turns a stored -0 into 0 (JSON.stringify), so the row
   the dialog holds no longer matches and remove leaves it alone. *)
let stash_number_equal left right =
  left = right
  && (left <> 0. || Float.sign_bit left = Float.sign_bit right)

let rec stash_json_equal left right =
  match (left, right) with
  | Json.Number x, Json.Number y -> (
      match (float_of_string_opt x, float_of_string_opt y) with
      | Some fx, Some fy -> stash_number_equal fx fy
      | _ -> x = y)
  | Json.Array xs, Json.Array ys ->
      List.length xs = List.length ys
      && List.for_all2 stash_json_equal xs ys
  | Json.Object xs, Json.Object ys ->
      List.length xs = List.length ys
      && List.for_all
           (fun (key, value) ->
             match Json.find key (Json.Object ys) with
             | Some other -> stash_json_equal value other
             | None -> false)
           xs
  | _ -> Json.equal left right

let stash_entry_equal (a : Tui_screens.stash_entry)
    (b : Tui_screens.stash_entry) =
  stash_number_equal a.timestamp_ms b.timestamp_ms
  && stash_json_equal a.prompt b.prompt

let stash_entries_equal left right =
  List.length left = List.length right
  && List.for_all2 stash_entry_equal left right

let load_stash ~path =
  match Tui_effects.read_file path with
  | None -> []
  | Some text -> parse_stash text

(* util/persistence.ts writeText: unique temp file + rename, so a
   reader in another terminal sees the old or the new content, never
   part of it, and two writers never share a temp name. Windows
   rename onto a briefly-open file retries EPERM/EACCES/EBUSY. *)
let write_text_atomic path content =
  Tui_effects.mkdir_p (Filename.dirname path);
  let temporary =
    Printf.sprintf "%s.%d.%d.tmp" path (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let write () =
    let channel = open_out_bin temporary in
    Fun.protect
      ~finally:(fun () -> close_out_noerr channel)
      (fun () -> output_string channel content)
  in
  let rec replace attempt =
    match Unix.rename temporary path with
    | () -> ()
    | exception Unix.Unix_error (error, _, _)
      when attempt < 20
           && (error = Unix.EPERM || error = Unix.EACCES
              || error = Unix.EBUSY) ->
        Thread.delay 0.01;
        replace (attempt + 1)
  in
  match write (); replace 0 with
  | () -> ()
  | exception error ->
      (try Sys.remove temporary with _ -> ());
      raise error

(* ---------- Flock (util/flock.ts) ----------
   Directory lock shared with the original and the Rust TUI: the
   same file key (the stash path) and lock directory
   (<state>/locks) name the same <sha1(key)>.lock directory, so
   terminals of either implementation exclude each other. A lock is
   stale after 60s without a heartbeat; waiters back off
   100ms * 1.7 (jitter +-30%) capped at 2s, for up to 5 minutes. *)

let flock_stale_ms = 60_000
let flock_timeout_ms = 5 * 60_000
let flock_base_delay_ms = 100
let flock_max_delay_ms = 2_000

let flock_lock_path ~dir key =
  Filename.concat dir (Project_id.sha1_hex key ^ ".lock")

let rec remove_tree path =
  match Unix.lstat path with
  | exception Unix.Unix_error _ -> ()
  | stats ->
      if stats.Unix.st_kind = Unix.S_DIR then begin
        (match Sys.readdir path with
         | entries ->
             Array.iter
               (fun name -> remove_tree (Filename.concat path name))
               entries
         | exception Sys_error _ -> ());
        try Unix.rmdir path with Unix.Unix_error _ -> ()
      end
      else try Sys.remove path with Sys_error _ -> ()

let flock_mtime_ms path =
  match Unix.stat path with
  | stats -> Some (stats.Unix.st_mtime *. 1000.)
  | exception Unix.Unix_error _ -> None

let flock_is_stale lock_dir stale_ms =
  let now = Unix.gettimeofday () *. 1000. in
  let stale_of path =
    Option.map (fun mtime -> now -. mtime > float_of_int stale_ms) (flock_mtime_ms path)
  in
  match stale_of (Filename.concat lock_dir "heartbeat") with
  | Some stale -> stale
  | None -> (
      match stale_of (Filename.concat lock_dir "meta.json") with
      | Some stale -> stale
      | None -> (
          match stale_of lock_dir with Some stale -> stale | None -> false))

let flock_token () =
  let bytes =
    try Some (Bytes.to_string (Platform.Process.random_bytes 16)) with _ -> None
  in
  match bytes with
  | Some bytes ->
      let buf = Buffer.create 32 in
      String.iter
        (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
        bytes;
      Buffer.contents buf
  | None ->
      Printf.sprintf "%d-%d-%d" (Unix.getpid ())
        (int_of_float (Unix.gettimeofday () *. 1000.))
        (Random.int 1_000_000_000)

let flock_iso_of_ms ms =
  let seconds = ms /. 1000. in
  let tm = Unix.gmtime seconds in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ"
    (tm.Unix.tm_year + 1900) (tm.Unix.tm_mon + 1) tm.Unix.tm_mday
    tm.Unix.tm_hour tm.Unix.tm_min tm.Unix.tm_sec
    (int_of_float ((seconds -. floor seconds) *. 1000.))

let flock_iso_now () = flock_iso_of_ms (Unix.gettimeofday () *. 1000.)

(* One acquisition attempt: Some release when the lock is ours, None
   when another owner holds it (or won the stale-break race). *)
let flock_try_acquire lock_dir stale_ms =
  let token = flock_token () in
  let meta_path = Filename.concat lock_dir "meta.json" in
  let heartbeat_path = Filename.concat lock_dir "heartbeat" in
  let make_lock_dir () =
    match Unix.mkdir lock_dir 0o700 with
    | () -> `Acquired
    | exception Unix.Unix_error (Unix.EEXIST, _, _) -> `Exists
  in
  let acquired =
    match make_lock_dir () with
    | `Acquired -> true
    | `Exists ->
        if not (flock_is_stale lock_dir stale_ms) then false
        else begin
          let breaker = lock_dir ^ ".breaker" in
          match Unix.mkdir breaker 0o700 with
          | exception Unix.Unix_error (Unix.EEXIST, _, _) ->
              (* a stale breaker is cleared for the next attempt *)
              (match flock_mtime_ms breaker with
               | Some mtime
                 when Unix.gettimeofday () *. 1000. -. mtime
                      > float_of_int stale_ms ->
                   remove_tree breaker
               | _ -> ());
              false
          | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) ->
              false
          | () ->
              Fun.protect
                ~finally:(fun () -> remove_tree breaker)
                (fun () ->
                  (* breaker ownership: only one contender cleans up *)
                  if not (flock_is_stale lock_dir stale_ms) then false
                  else begin
                    remove_tree lock_dir;
                    match make_lock_dir () with
                    | `Acquired -> true
                    | `Exists -> false
                  end)
        end
  in
  if not acquired then None
  else begin
    let write_exclusive path content =
      let fd =
        Unix.openfile path
          [ Unix.O_CLOEXEC; Unix.O_CREAT; Unix.O_EXCL; Unix.O_WRONLY ]
          0o600
      in
      Fun.protect
        ~finally:(fun () -> Unix.close fd)
        (fun () ->
          ignore
            (Unix.write fd (Bytes.of_string content) 0
               (String.length content)))
    in
    (match write_exclusive heartbeat_path "" with
     | () -> ()
     | exception _ ->
         remove_tree lock_dir;
         failwith
           "Lock acquired but heartbeat already existed (possible \
            compromise).");
    let meta =
      Json.Object
        [
          ("token", Json.String token);
          ("pid", Json.Number (string_of_int (Unix.getpid ())));
          ( "hostname",
            Json.String
              (try Unix.gethostname () with _ -> "") );
          ("createdAt", Json.String (flock_iso_now ()));
        ]
    in
    (match
       write_exclusive meta_path (Json.to_string_pretty meta)
     with
     | () -> ()
     | exception _ ->
         remove_tree lock_dir;
         failwith
           "Lock acquired but meta.json already existed (possible \
            compromise).");
    (* heartbeat: a long critical section must not read as stale *)
    let released = ref false in
    let interval = max 0.1 (float_of_int stale_ms /. 3000.) in
    ignore
      (Thread.create
         (fun () ->
           let rec beat waited =
             if not !released then begin
               Thread.delay 0.05;
               let waited = waited +. 0.05 in
               if waited >= interval then begin
                 (try
                    let now = Unix.gettimeofday () in
                    Unix.utimes heartbeat_path now now
                  with _ -> ());
                 beat 0.
               end
               else beat waited
             end
           in
           beat 0.)
         ());
    let release () =
      released := true;
      let current =
        match Tui_effects.read_file meta_path with
        | None ->
            failwith
              "Refusing to release: lock is compromised (metadata \
               missing)."
        | Some raw -> (
            match Json.parse raw with
            | Error _ ->
                failwith
                  "Refusing to release: lock is compromised (metadata \
                   invalid)."
            | Ok json -> Json.find "token" json)
      in
      (* token check: never delete a lock re-acquired by another *)
      if current <> Some (Json.String token) then
        failwith "Refusing to release: lock token mismatch (not the owner).";
      remove_tree lock_dir
    in
    Some release
  end

let with_flock ?(stale_ms = flock_stale_ms) ?(timeout_ms = flock_timeout_ms)
    ?(base_delay_ms = flock_base_delay_ms)
    ?(max_delay_ms = flock_max_delay_ms) ~dir key f =
  Tui_effects.mkdir_p dir;
  let lock_dir = flock_lock_path ~dir key in
  let deadline = Unix.gettimeofday () +. (float_of_int timeout_ms /. 1000.) in
  let rec acquire delay_ms =
    match flock_try_acquire lock_dir stale_ms with
    | Some release -> release
    | None ->
        if Unix.gettimeofday () > deadline then
          failwith ("Timed out waiting for lock: " ^ key);
        let jitter_span = delay_ms * 30 / 100 in
        let jitter =
          if jitter_span = 0 then 0
          else Random.int ((2 * jitter_span) + 1) - jitter_span
        in
        Thread.delay (float_of_int (max 0 (delay_ms + jitter)) /. 1000.);
        acquire (min max_delay_ms (delay_ms * 17 / 10))
  in
  let release = acquire base_delay_ms in
  match f () with
  | value ->
      release ();
      value
  | exception error ->
      (try release () with _ -> ());
      raise error

(* prompt/stash.tsx update(): edits run one at a time in this
   process (pending chain) and under the flock across terminals;
   the file is re-read under the lock, never written back from a
   cached list. The result list is what JSONL retains, including
   omitted optional fields. *)
let stash_mutex = Mutex.create ()

let stash_update ~path edit =
  Mutex.lock stash_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock stash_mutex)
    (fun () ->
      let locks = Filename.concat (Filename.dirname path) "locks" in
      with_flock ~dir:locks path (fun () ->
          let text =
            match Tui_effects.read_file path with
            | Some text -> text
            | None ->
                if Sys.file_exists path then
                  failwith ("Cannot read stash file: " ^ path)
                else ""
          in
          let entries, value = edit (parse_stash text) in
          let next = serialize_stash (take_last_stash entries) in
          if next <> text then write_text_atomic path next;
          (value, parse_stash next)))

(* loaded: one update at startup self-heals the file (cap, invalid
   lines, normalization), then kept prompt media is pruned. *)
let stash_loaded ~path =
  let _, entries = stash_update ~path (fun entries -> (entries, ())) in
  Prompt_attach.prune_prompt_media (Filename.dirname path);
  entries

let stash_push_prompt ~path ~now_ms prompt =
  let text =
    match Json.find "text" prompt with
    | Some (Json.String text) -> text
    | _ -> ""
  in
  let trimmed, entries =
    stash_update ~path (fun entries ->
        let entries =
          entries
          @ [
              {
                Tui_screens.stash_id = "";
                text;
                timestamp_ms = floor now_ms;
                prompt = normalize_stash_prompt prompt;
              };
            ]
        in
        (entries, List.length entries > max_stash_entries))
  in
  if trimmed then
    Prompt_attach.prune_prompt_media (Filename.dirname path);
  entries

let stash_push ~path ~now_ms text =
  stash_push_prompt ~path ~now_ms
    (Json.Object
       [
         ("text", Json.String text);
         ("files", Json.Array []);
         ("agents", Json.Array []);
         ("skills", Json.Array []);
         ("pasted", Json.Array []);
         ("mode", Json.String "normal");
       ])

let stash_pop ~path =
  stash_update ~path (fun entries ->
      match List.rev entries with
      | [] -> (entries, None)
      | last :: rest -> (List.rev rest, Some last))

(* remove(entry): another terminal may have moved or removed this
   row since the dialog opened, so match the last deep-equal entry
   in the freshly read list; no match leaves the file alone. *)
let stash_remove_entry ~path (target : Tui_screens.stash_entry) =
  stash_update ~path (fun entries ->
      let rec find_last index found = function
        | [] -> found
        | (entry : Tui_screens.stash_entry) :: rest ->
            let found =
              if stash_entry_equal entry target then Some index
              else found
            in
            find_last (index + 1) found rest
      in
      match find_last 0 None entries with
      | None -> (entries, None)
      | Some index ->
          ( List.filteri (fun i _ -> i <> index) entries,
            Some (List.nth entries index) ))

let stash_remove ~path stash_id =
  let _, entries =
    stash_update ~path (fun entries ->
        match
          List.find_opt
            (fun (entry : Tui_screens.stash_entry) ->
              entry.stash_id = stash_id)
            entries
        with
        | None -> (entries, ())
        | Some target ->
            let rec find_last index found = function
              | [] -> found
              | (entry : Tui_screens.stash_entry) :: rest ->
                  let found =
                    if stash_entry_equal entry target then Some index
                    else found
                  in
                  find_last (index + 1) found rest
            in
            (match find_last 0 None entries with
             | None -> (entries, ())
             | Some index ->
                 (List.filteri (fun i _ -> i <> index) entries, ())))
  in
  entries

let write_stash ~path entries =
  let _, kept = stash_update ~path (fun _ -> (entries, ())) in
  kept

(* ---------- stash watch (util/watch.ts safeWatch) ----------
   The original watches the state directory and reloads when
   prompt-stash.jsonl changes, so a push/pop/remove in another
   terminal lands in this one's list (and open dialog) live. This
   replica polls the file content on the idle loop instead of
   inotify, honoring the same disable switch; the file holds at
   most 50 small entries. *)
let stash_watch_disabled ?(getenv = Sys.getenv_opt) () =
  let disabled =
    match getenv "OPENCODE_FILEWATCHER_DISABLE" with
    | Some _ as value -> value
    | None -> getenv "OPENCODE_DISABLE_FILEWATCHER"
  in
  match disabled with
  | Some value ->
      value = "1" || String.lowercase_ascii value = "true"
  | None -> false

type stash_watcher = {
  watch_path : string;
  mutable watch_text : string option;
}

let stash_watcher_create ~path = { watch_path = path; watch_text = None }

(* Some entries when the file changed since the last poll (or, on
   the first poll, when it differs from what the caller shows). *)
let stash_watch_poll ?getenv watcher ~current =
  if stash_watch_disabled ?getenv () then None
  else begin
    let text =
      match Tui_effects.read_file watcher.watch_path with
      | Some text -> text
      | None -> ""
    in
    match watcher.watch_text with
    | Some previous when previous = text -> None
    | _ ->
        watcher.watch_text <- Some text;
        let entries = parse_stash text in
        if stash_entries_equal entries current then None else Some entries
  end

(* ---------- DialogShellOutput polling ---------- *)

let shell_page_bytes = 64 * 1024
let shell_poll_interval_ms = 1000

type shell_poll = {
  cursor : int option;
  output : string;
  omitted : bool;
  missing : bool;
  error : string option;
}

let shell_poll_init =
  { cursor = None; output = ""; omitted = false; missing = false; error = None }

type shell_page = { page_output : string; page_cursor : int; page_size : int }

(* load(): first read seeks to size-PAGE_BYTES (omitted when >0),
   then appends pages, tail-capped by TextBoundary.tail at
   PAGE_BYTES UTF-16 units without splitting a character
   (Tui_screens.shell_tail) -- a byte tail cut CJK output to a
   third of the page and could split a character. Returns the
   next poll state and whether more data is immediately
   available. *)
let shell_poll_step poll ~head_size page =
  let cursor, omitted =
    match poll.cursor with
    | Some cursor -> (cursor, poll.omitted)
    | None ->
        let start = max 0 (head_size - shell_page_bytes) in
        (start, start > 0)
  in
  let advanced = page.page_cursor > cursor in
  let joined = poll.output ^ page.page_output in
  let output, tail_omitted = Tui_screens.shell_tail joined in
  let omitted = omitted || tail_omitted in
  ( {
      cursor = Some page.page_cursor;
      output;
      omitted;
      missing = false;
      error = None;
    },
    advanced && page.page_cursor < page.page_size )

let shell_poll_error poll ~not_found =
  {
    poll with
    missing = not_found;
    error =
      Some
        (if not_found then "Shell output is no longer available."
         else "Unable to read shell output. Retrying…");
  }

let shell_view_of ~command ~status poll =
  {
    Tui_screens.shell_command = command;
    shell_status = status;
    shell_output = (if poll.output = "" then None else Some poll.output);
    shell_omitted = poll.omitted;
    shell_error = poll.error;
  }

(* ---------- DialogUsage ---------- *)

(* usage.limits wire shape (schema/usage-limits.ts Info, decoded
   by Usage_limits.info_of_json): null = not signed in to Console;
   an Info object = loaded. Rows are computed the way
   component/usage.tsx computes them: Go windows first, then every
   catalog model a budget limits (modelUsage over the model's
   cost/context and its provider's integration), sorted by model
   name localeCompare. Without a catalog no model row can be
   priced, so only Go windows list. *)

let limited_model_of (_snapshot : Models_catalog.snapshot)
    (model : Models_catalog.model_info) : Tui_screens.limited_model =
  {
    Tui_screens.limited_id = model.id;
    limited_provider_id = model.provider_id;
    limited_cost_input =
      List.map (fun (cost : Models_catalog.cost) -> cost.input) model.cost;
    limited_context = model.limit_context;
  }

let usage_rows_of_info ?(catalog = []) ?now_ms (info : Usage_limits.info) =
  let go =
    match info.go with
    | None -> []
    | Some go ->
        [
          ("rolling", "5-hour", go.rolling);
          ("weekly", "Weekly", go.weekly);
          ("monthly", "Monthly", go.monthly);
        ]
        |> List.map (fun (window, title, (meter : Usage_limits.meter)) ->
               Tui_dialogs.usage_row
                 ~value:("go:" ^ window) ~title ~category:"OpenCode Go"
                 ~description:
                   ("resets "
                   ^ Tui_screens.format_reset ?now_ms
                       (float_of_int meter.resets_at))
                 ~footer:
                   (* Math.round: halves go toward +infinity, so a
                      (schema-finite) negative percent rounds like
                      JS, not Float.round's away-from-zero *)
                   (Printf.sprintf "%d%% used"
                      (int_of_float (Float.floor (meter.percent +. 0.5))))
                 ~footer_danger:meter.limited ())
  in
  let models =
    catalog
    |> List.concat_map (fun (snapshot : Models_catalog.snapshot) ->
           List.map
             (fun (model : Models_catalog.model_info) ->
               let limited = limited_model_of snapshot model in
               let provider =
                 Some
                   ( snapshot.provider.id,
                     snapshot.provider.integration_id )
               in
               (model, limited, Tui_screens.model_usage_of info limited provider))
             snapshot.models)
    |> List.filter_map (fun (model, limited, usage) ->
           Option.map (fun usage -> (model, limited, usage)) usage)
    |> List.sort (fun ((a : Models_catalog.model_info), _, _)
                      ((b : Models_catalog.model_info), _, _) ->
           Fuzzy.locale_compare a.name b.name)
  in
  let rows =
    List.map
      (fun ((model : Models_catalog.model_info), limited,
            (usage : Tui_screens.model_usage)) ->
        let level = Tui_screens.usage_level_of usage limited in
        let detail : Tui_dialogs.usage_model_detail =
          {
            model_name = model.name;
            left = Some (Tui_util.format_dollars usage.usage_left);
            resets =
              Some
                (Tui_screens.format_reset ?now_ms
                   (float_of_int usage.usage_resets_at));
            short =
              level = Tui_screens.Usage_out
              || level = Tui_screens.Usage_reached;
            reached = usage.usage_reached;
            limits =
              List.map
                (fun (item : Tui_screens.model_limit) ->
                  ( Tui_util.format_dollars item.limit_spent,
                    Tui_util.format_dollars item.limit_budget.limit,
                    Tui_screens.limit_scope item.limit_budget
                      info.workspace_name ))
                usage.usage_limits;
          }
        in
        Tui_dialogs.usage_row
          ~value:(model.provider_id ^ "/" ^ model.id) ~title:model.name
          ?category:(if go <> [] then Some "Console limits" else None)
          ~footer:
            (Tui_util.format_dollars usage.usage_left ^ " left")
          ~left:usage.usage_left
          ~footer_danger:
            (level = Tui_screens.Usage_out
            || level = Tui_screens.Usage_reached)
          ~footer_selected_only:true
          ?label:(Tui_screens.limit_label (Some usage) limited)
          ~detail ())
      models
  in
  let resets =
    match models with
    | [] -> None
    | (_, _, first) :: rest ->
        let earliest =
          List.fold_left
            (fun acc (_, _, (usage : Tui_screens.model_usage)) ->
              min acc usage.usage_resets_at)
            first.usage_resets_at rest
        in
        Some
          ((if go <> [] then "Console limits reset" else "Resets")
          ^ " "
          ^ Tui_screens.format_reset ?now_ms (float_of_int earliest))
  in
  (go, rows, resets)

let usage_state_of_json ?catalog ?now_ms = function
  | Json.Null -> Tui_effects.Usage_signed_out
  | json -> (
      match Usage_limits.info_of_json json with
      | None -> Tui_effects.Usage_loading
      | Some info ->
          let go, rows, resets =
            usage_rows_of_info ?catalog ?now_ms info
          in
          Tui_effects.Usage_limits
            {
              workspace = info.workspace_name;
              resets;
              go =
                List.map
                  (fun (row : Tui_dialogs.usage_row) ->
                    ( row.usage_title,
                      Option.value row.usage_description ~default:"",
                      Option.value row.usage_footer ~default:"" ))
                  go;
              rows =
                List.map
                  (fun (row : Tui_dialogs.usage_row) ->
                    (row.usage_title, row.usage_footer))
                  rows;
            })

(* Signed-in check mirrors usage.tsx: no Console credential means
   limits resolve to null without a request. A signed-in fetch
   that has not landed yet is Loading, not session figures. *)
let usage_lines_of ?catalog ?now_ms ~signed_in ~fetch_limits ~tokens:_ ~cost:_
    ~model_name:_ () =
  if not signed_in then Tui_effects.usage_lines Tui_effects.Usage_signed_out
  else
    match fetch_limits () with
    | None -> Tui_effects.usage_lines Tui_effects.Usage_loading
    | Some json ->
        Tui_effects.usage_lines
          (usage_state_of_json ?catalog ?now_ms json)

let usage_view_of_json ?catalog ?now_ms = function
  | Json.Null -> Tui_dialogs.Usage_signed_out_view
  | json -> (
      match Usage_limits.info_of_json json with
      | None -> Tui_dialogs.Usage_loading_view
      | Some info ->
          let go, rows, resets =
            usage_rows_of_info ?catalog ?now_ms info
          in
          let description =
            [
              Option.map
                (fun name -> "Workspace: " ^ name)
                info.workspace_name;
              resets;
            ]
            |> List.filter_map Fun.id
            |> String.concat " \u{00b7} "
          in
          Tui_dialogs.Usage_limits_view
            { description; rows = go @ rows })

let usage_view_of ?catalog ?now_ms ~signed_in ~fetch_limits ~tokens:_ ~cost:_
    ~model_name:_ () =
  if not signed_in then Tui_dialogs.Usage_signed_out_view
  else
    match fetch_limits () with
    | None -> Tui_dialogs.Usage_loading_view
    | Some json -> usage_view_of_json ?catalog ?now_ms json

(* ---------- assembled screens snapshot ---------- *)

type env = {
  paths : Platform.Paths.t;
  directory : string;
  version : string;
  channel : string;
  store : Session_store.t;
  (* Shared session-deep state (attach_db'd): fork/revert go
     through it, never a throwaway. *)
  deep : Session_deep.state option;
  current_session_id : string option;
  server_urls : string list;
  signed_in : bool;
  fetch_limits : unit -> Json.t option;
  project_info : project_info option;
  fetch_update : string -> (string, string) result;
  model_name : string option;
  tokens : int option;
  cost : float;
}

(* ---------- feature-plugin panels (diff/stats) ---------- *)

(* diff-viewer.tsx default source "branch": file rows against the
   merge base with the default branch (origin/HEAD), falling back
   to HEAD when no remote default exists; untracked files list as
   added. Rows only (file/status/+/-), no patch bodies. *)
let diff_lines_of ~directory =
  let git args = Worktree.git_run ~cwd:directory args in
  let code, _, _ = git [ "rev-parse"; "--git-dir" ] in
  if code <> 0 then []
  else
    let trim = Http_server.trim in
    let base =
      let code, stdout, _ =
        git [ "symbolic-ref"; "--short"; "refs/remotes/origin/HEAD" ]
      in
      if code = 0 && trim stdout <> "" then
        let code, stdout, _ =
          git [ "merge-base"; trim stdout; "HEAD" ]
        in
        if code = 0 && trim stdout <> "" then trim stdout else "HEAD"
      else "HEAD"
    in
    let has_head =
      let code, _, _ = git [ "rev-parse"; "--verify"; "HEAD" ] in
      code = 0
    in
    let ref_ =
      if has_head then base
      else "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    in
    let _, name_status, _ =
      git
        [
          "diff"; "--no-ext-diff"; "--no-renames"; "--name-status"; "-z";
          ref_; "--"; ".";
        ]
    in
    let _, numstat, _ =
      git
        [
          "diff"; "--no-ext-diff"; "--no-renames"; "--numstat"; "-z";
          ref_; "--"; ".";
        ]
    in
    let nuls text =
      String.split_on_char '\000' text
      |> List.filter (fun part -> part <> "")
    in
    let rec pairs acc = function
      | code :: file :: rest -> pairs ((file, code) :: acc) rest
      | _ -> List.rev acc
    in
    let items = pairs [] (nuls name_status) in
    let stats =
      nuls numstat
      |> List.filter_map (fun row ->
             match String.split_on_char '\t' row with
             | additions :: deletions :: file :: _ ->
                 Some
                   ( file,
                     ( int_of_string_opt additions
                       |> Option.value ~default:0,
                       int_of_string_opt deletions
                       |> Option.value ~default:0 ) )
             | _ -> None)
    in
    let _, porcelain, _ =
      git
        [
          "--no-optional-locks"; "status"; "--porcelain=v1";
          "--untracked-files=all"; "--no-renames"; "-z"; "--"; ".";
        ]
    in
    (* Hashtbl lookups: mem_assoc/assoc_opt per row was O(n^2)
       on a 10k+ untracked list *)
    let known = Hashtbl.create 64 in
    List.iter (fun (file, _) -> Hashtbl.replace known file ()) items;
    let stats_by_file = Hashtbl.create 64 in
    List.iter
      (fun (file, pair) -> Hashtbl.replace stats_by_file file pair)
      stats;
    let untracked =
      nuls porcelain
      |> List.filter_map (fun item ->
             if
               String.length item >= 4
               && String.sub item 0 2 = "??"
             then
               let file = String.sub item 3 (String.length item - 3) in
               if Hashtbl.mem known file then None
               else Some (file, "A")
             else None)
    in
    (items @ untracked)
    |> List.sort (fun (a, _) (b, _) -> String.compare a b)
    |> List.map (fun (file, code) ->
           let status =
             if code = "" then "M" else String.sub code 0 1
           in
           let additions, deletions =
             Option.value (Hashtbl.find_opt stats_by_file file) ~default:(0, 0)
           in
           Printf.sprintf "%s %s +%d -%d" status file additions
             deletions)

(* stats.tsx poster metrics (stats-data.ts): tokens compact,
   best streak, active days, sessions, over the whole store. *)
let stats_number value =
  let format scaled suffix =
    let text = Printf.sprintf "%.1f" scaled in
    let text =
      if
        String.length text >= 2
        && String.sub text (String.length text - 2) 2 = ".0"
      then String.sub text 0 (String.length text - 2)
      else text
    in
    text ^ suffix
  in
  if value < 1000. then Printf.sprintf "%.0f" value
  else if value < 1_000_000. then format (value /. 1000.) "K"
  else if value < 1_000_000_000. then format (value /. 1_000_000.) "M"
  else if value < 1_000_000_000_000. then
    format (value /. 1_000_000_000.) "B"
  else format (value /. 1_000_000_000_000.) "T"

let stats_lines_of store =
  let sessions = Session_store.list store ~limit:100000 () in
  let tokens = ref 0. in
  let days = Hashtbl.create 64 in
  List.iter
    (fun (listed : Session.t) ->
      (* listed may be metadata; scan history uncached, one
         session at a time, without pinning it in the store *)
      let session =
        Option.value
          (Session_store.load_uncached store listed.Session.id)
          ~default:listed
      in
      List.iter
        (function
          | Message.Assistant message ->
              (match message.tokens with
               | Some t ->
                   tokens :=
                     !tokens +. t.Message.input +. t.output
                     +. t.reasoning +. t.cache_read +. t.cache_write
               | None -> ());
              let day =
                Int64.to_float message.base.time_created
                /. 86_400_000.
                |> int_of_float
              in
              Hashtbl.replace days day ()
          | _ -> ())
        (Session.history session))
    sessions;
  if sessions = [] then []
  else
    let sorted_days =
      Hashtbl.fold (fun day () acc -> day :: acc) days []
      |> List.sort compare
    in
    let best_streak =
      let rec go best current = function
        | [] -> max best current
        | [ _ ] -> max best current
        | a :: (b :: _ as rest) ->
            if b = a + 1 then go best (current + 1) rest
            else go (max best current) 1 rest
      in
      match sorted_days with [] -> 0 | _ -> go 1 1 sorted_days
    in
    [
      "TOKENS " ^ stats_number !tokens;
      Printf.sprintf "best streak %d" best_streak;
      Printf.sprintf "active days %d" (List.length sorted_days);
      Printf.sprintf "sessions %d" (List.length sessions);
    ]

(* diff-viewer working source: git diff HEAD in the session
   directory (vcs.diff mode working, context 12). Empty outside
   a repository. *)
let diff_files_of_directory directory =
  let command =
    Printf.sprintf
      "GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never git -C %s -c core.quotepath=false diff --no-color --no-ext-diff </dev/null \
       --no-renames -U12 HEAD 2>%s"
      (Filename.quote directory) Platform.Process.devnull_path
  in
  match Unix.open_process_in command with
  | exception _ -> []
  | channel ->
      let buffer = Buffer.create 8192 in
      (try
         while true do
           Buffer.add_channel buffer channel 8192
         done
       with End_of_file -> ());
      ignore (Unix.close_process_in channel);
      Tui_feature.parse_patch (Buffer.contents buffer)

(* diff-viewer sources (diff-viewer.tsx + plugin/vcs/git.ts):
   working = vs HEAD, branch/committed = merge-base(review base,
   HEAD) vs working tree / HEAD, turn = session.diff. The review
   base is vcs.base(): the branch this one was created from
   (reflog), else the default branch when HEAD is on it; a
   feature branch created from HEAD or a detached HEAD has no
   base and the viewer asks the user to choose one. Returns
   files + source detail. *)
let git_text_of directory args =
  let code, stdout, _ = Worktree.git_run ~cwd:directory args in
  (code, String.trim stdout)

let git_lines_of directory args =
  let code, stdout, _ = Worktree.git_run ~cwd:directory args in
  if code <> 0 then []
  else
    String.split_on_char '\n' stdout
    |> List.map String.trim
    |> List.filter (fun line -> line <> "")

let diff_has_head directory =
  match git_text_of directory [ "rev-parse"; "--verify"; "HEAD" ] with
  | 0, _ -> true
  | _ -> false

(* git.ts defaultBranch: the primary remote's HEAD, else the
   configured init.defaultBranch, else main, else master. *)
let diff_default_branch directory =
  let remotes = git_lines_of directory [ "remote" ] in
  let primary =
    if List.mem "origin" remotes then Some "origin"
    else
      match remotes with
      | [ only ] -> Some only
      | _ ->
          if List.mem "upstream" remotes then Some "upstream"
          else List.nth_opt remotes 0
  in
  let from_remote =
    match primary with
    | None -> None
    | Some remote -> (
        match
          git_text_of directory
            [ "symbolic-ref"; "refs/remotes/" ^ remote ^ "/HEAD" ]
        with
        | 0, ref_ ->
            let ref_ =
              if
                String.length ref_ > 13
                && String.sub ref_ 0 13 = "refs/remotes/"
              then String.sub ref_ 13 (String.length ref_ - 13)
              else ref_
            in
            let prefix = remote ^ "/" in
            if
              String.length ref_ > String.length prefix
              && String.sub ref_ 0 (String.length prefix) = prefix
            then
              Some
                ( String.sub ref_ (String.length prefix)
                    (String.length ref_ - String.length prefix),
                  ref_ )
            else None
        | _ -> None)
  in
  match from_remote with
  | Some _ -> from_remote
  | None ->
      let locals =
        git_lines_of directory
          [ "for-each-ref"; "--format=%(refname:lstrip=2)"; "refs/heads" ]
      in
      let configured =
        match git_text_of directory [ "config"; "init.defaultBranch" ] with
        | 0, name when name <> "" && List.mem name locals ->
            Some (name, name)
        | _ -> None
      in
      (match configured with
       | Some _ -> configured
       | None ->
           if List.mem "main" locals then Some ("main", "main")
           else if List.mem "master" locals then Some ("master", "master")
           else None)

(* git.ts namedRef: a creation hint must identify a branch, not
   HEAD, an object ID, or a revision expression. *)
let diff_named_ref directory input =
  let bad_char =
    String.exists
      (fun c ->
        c = '~' || c = '^' || c = ':' || c = '@' || c = '{' || c = '}'
        || c = ' ' || c = '\t' || c = '\n' || c = '\r')
      input
  in
  let ends_head =
    String.length input >= 5
    && String.sub input (String.length input - 5) 5 = "/HEAD"
  in
  if input = "HEAD" || ends_head || bad_char then None
  else
    match
      git_text_of directory
        [
          "rev-parse";
          "--symbolic-full-name";
          "--verify";
          "--end-of-options";
          input;
        ]
    with
    | 0, ref_
      when String.length ref_ > 11
           && (String.sub ref_ 0 11 = "refs/heads/"
               || (String.length ref_ > 13
                   && String.sub ref_ 0 13 = "refs/remotes/"))
           && not
                (String.length ref_ >= 5
                && String.sub ref_ (String.length ref_ - 5) 5 = "/HEAD") ->
        (match
           git_text_of directory
             [ "rev-parse"; "--verify"; "--end-of-options"; ref_ ^ "^{commit}" ]
         with
         | 0, _ ->
             let name =
               if String.sub ref_ 0 11 = "refs/heads/" then
                 String.sub ref_ 11 (String.length ref_ - 11)
               else
                 let rest =
                   String.sub ref_ 13 (String.length ref_ - 13)
                 in
                 match String.index_opt rest '/' with
                 | Some i ->
                     String.sub rest (i + 1) (String.length rest - i - 1)
                 | None -> rest
             in
             Some (name, ref_)
         | _ -> None)
    | _ -> None

type diff_base_result =
  | Diff_base_none (* no HEAD: vcs.base() is null *)
  | Diff_base_error (* "Choose a review base" *)
  | Diff_base of string * string (* name, ref *)

(* git.ts base() *)
let diff_base_of directory =
  if not (diff_has_head directory) then Diff_base_none
  else
    let current =
      match
        git_text_of directory
          [ "symbolic-ref"; "--quiet"; "--short"; "HEAD" ]
      with
      | 0, name when name <> "" -> Some name
      | _ -> None
    in
    match current with
    | None -> Diff_base_error
    | Some current ->
        let history =
          git_lines_of directory
            [
              "reflog";
              "show";
              "--max-count=256";
              "--format=%H%x00%gs";
              "refs/heads/" ^ current;
            ]
          |> List.filter_map (fun line ->
                 match String.index_opt line '\000' with
                 | Some i ->
                     let commit = String.sub line 0 i in
                     let message =
                       String.sub line (i + 1)
                         (String.length line - i - 1)
                     in
                     let hex =
                       commit <> ""
                       && String.for_all
                            (fun c ->
                              (c >= '0' && c <= '9')
                              || (c >= 'a' && c <= 'f'))
                            commit
                     in
                     if hex then Some (commit, message) else None
                 | None -> None)
        in
        let renamed =
          List.exists
            (fun (_, message) ->
              String.length message >= 16
              && String.sub message 0 16 = "Branch: renamed ")
            history
        in
        let creation =
          if renamed then None
          else
            List.find_opt
              (fun (_, message) ->
                String.length message >= 21
                && String.sub message 0 21 = "branch: Created from ")
              history
        in
        let from_reflog =
          match creation with
          | Some (commit, message) ->
              let origin =
                String.sub message 21 (String.length message - 21)
              in
              if origin = "" then None
              else
                (match diff_named_ref directory origin with
                 | Some (name, ref_) when name <> current ->
                     let ancestor ref_ =
                       let len = String.length commit in
                       len >= 40 && len <= 64
                       &&
                       match
                         git_text_of directory
                           [ "merge-base"; "--is-ancestor"; commit; ref_ ]
                       with
                       | 0, _ -> true
                       | _ -> false
                     in
                     if ancestor "HEAD" && ancestor ref_ then
                       Some (name, ref_)
                     else None
                 | _ -> None)
          | None -> None
        in
        (match from_reflog with
         | Some (name, ref_) -> Diff_base (name, ref_)
         | None -> (
             match diff_default_branch directory with
             | Some (name, ref_) when current = name -> (
                 match diff_named_ref directory ref_ with
                 | Some (_, candidate_ref) -> Diff_base (name, candidate_ref)
                 | None -> Diff_base_error)
             | _ -> Diff_base_error))

let diff_merge_base directory base_ref =
  match
    git_text_of directory
      [ "rev-parse"; "--verify"; "--end-of-options"; base_ref ^ "^{commit}" ]
  with
  | 0, resolved when resolved <> "" -> (
      match git_text_of directory [ "merge-base"; resolved; "HEAD" ] with
      | 0, merge_base when merge_base <> "" -> Some merge_base
      | _ -> None)
  | _ -> None

(* DiffBaseDialog branch list (vcs.branch.list, plugin/vcs/git.ts
   branches): local and remote names with the refs/heads|remotes
   namespace stripped, symbolic refs (remote HEAD) excluded,
   newest committerdate first, search is a trimmed case-insensitive
   substring and the limit applies after filtering. *)
let diff_branches_search directory ~search ~limit =
  let search = String.lowercase_ascii (String.trim search) in
  let code, stdout, _ =
    Worktree.git_run ~cwd:directory
      [
        "for-each-ref";
        "--sort=refname";
        "--sort=-committerdate";
        "--format=%(refname:lstrip=2)%00%(symref)";
        "refs/heads";
        "refs/remotes";
      ]
  in
  if code <> 0 then []
  else
    let contains haystack needle =
      let h = String.length haystack and n = String.length needle in
      let rec go i =
        i + n <= h && (String.sub haystack i n = needle || go (i + 1))
      in
      n = 0 || go 0
    in
    String.split_on_char '\n' stdout
    |> List.filter_map (fun line ->
           match String.index_opt line '\000' with
           | None -> None
           | Some sep ->
               let name = String.sub line 0 sep in
               let symref =
                 String.sub line (sep + 1) (String.length line - sep - 1)
               in
               if name = "" || symref <> "" then None
               else if
                 search <> ""
                 && not (contains (String.lowercase_ascii name) search)
               then None
               else Some name)
    |> List.filteri (fun i _ -> i < limit)

let diff_branches_of directory =
  diff_branches_search directory ~search:"" ~limit:100

(* vcs.branch.list failure surface for DiffBaseDialog: a non-git
   directory (or git failure) is an error, not an empty list *)
let diff_branches_search_result directory ~search ~limit =
  let code, _, stderr =
    Worktree.git_run ~cwd:directory [ "rev-parse"; "--git-dir" ]
  in
  if code <> 0 then
    Error (if String.trim stderr = "" then "not a git repository" else String.trim stderr)
  else Ok (diff_branches_search directory ~search ~limit)

(* Untracked files are diffed whole (--unified=1000000) and the
   patch is kept in the sidebar/diff state, then re-made on every
   refresh: an 8 MB untracked log cost ~2x its size resident plus
   the same again in garbage per turn. Past this size only the
   header is kept and additions are counted by streaming the file
   (the original renders such a diff, but a 1 MB+ added file is
   not readable in a terminal pane anyway). Low-memory mode: 256 KB. *)
let untracked_patch_cap () =
  Gc_policy.by_tier ~full:(1024 * 1024) ~t128:(256 * 1024) ~t64:(128 * 1024)
    ~t32:(64 * 1024) ()

(* Bounded untracked work. The original vcs.diff caps the total
   patch payload at 10 MB and capped rows fall back to an empty
   patch (vcs.ts + git.ts, mirrored in Server_gap.vcs_diff), and
   it loads async behind a loading state. Our diff files are
   built in-process, so an unbounded per-untracked
   `git diff --no-index` spawn (plus streaming every >cap file
   end to end for its line count) held build_data -- and every
   panel queued behind it (/diff, /stats) and the startup
   "Loading session" footer -- for minutes in a repo with
   13k untracked files / 15 GB of build output. One budget per
   diff load: past any limit a row keeps its header (the
   original's capped-row shape) and additions are counted by
   streaming only while the byte/deadline budget lasts; binary
   files count 0 from an 8 KB sniff, like git numstat. Normal
   repos (a few hundred changes) never reach a limit. *)
type untracked_budget = {
  deadline : float;
  mutable spawns : int;
  mutable patch_bytes : int;
  mutable counted_bytes : int;
}

let untracked_budget () =
  {
    deadline = Unix.gettimeofday () +. 1.0;
    spawns = 0;
    patch_bytes = 0;
    counted_bytes = 0;
  }

(* Exact additions for a regular file without a git spawn, while
   budget lasts. None = budget exhausted (caller shows 0, the
   capped-row fallback); binary (NUL in the first 8000 bytes,
   git's rule) is Some 0 without reading the rest. *)
let untracked_count_lines budget path size =
  if
    budget.counted_bytes + size > 16 * 1024 * 1024
    || Unix.gettimeofday () > budget.deadline
  then None
  else
    try
      let fd = Unix.openfile path [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
      Fun.protect
        ~finally:(fun () -> Unix.close fd)
        (fun () ->
          let chunk = Bytes.create 65536 in
          let rec loop lines last first =
            if Unix.gettimeofday () > budget.deadline then None
            else
              match Unix.read fd chunk 0 (Bytes.length chunk) with
              | 0 ->
                  Some
                    (if last <> '\n' && last <> '\000' then lines + 1
                     else lines)
              | n ->
                  budget.counted_bytes <- budget.counted_bytes + n;
                  if
                    first
                    && (let rec has_nul i =
                          i < min n 8000
                          && (Bytes.unsafe_get chunk i = '\000'
                              || has_nul (i + 1))
                        in
                        has_nul 0)
                  then Some 0
                  else begin
                    let lines = ref lines in
                    for i = 0 to n - 1 do
                      if Bytes.unsafe_get chunk i = '\n' then incr lines
                    done;
                    loop !lines (Bytes.get chunk (n - 1)) false
                  end
          in
          loop 0 '\000' true)
    with _ -> None

let untracked_row budget ~directory ~status file =
  let path =
    if Filename.is_relative file then Filename.concat directory file else file
  in
  (* past the deadline the row is capped regardless; skip the
     per-file lstat too (13k stats on a slow fs outlasted the
     budget on their own) *)
  if Unix.gettimeofday () > budget.deadline then
    Some
      {
        Tui_feature.file;
        patch = "";
        additions = 0;
        deletions = 0;
        status;
      }
  else
  let stat =
    try Some (Unix.LargeFile.lstat path) with _ -> None
  in
  match stat with
  | None ->
      (* track_no_head deleted entry: no file to diff, row stays *)
      if status = "deleted" then
        Some
          {
            Tui_feature.file;
            patch = "";
            additions = 0;
            deletions = 0;
            status;
          }
      else None
  | Some st ->
      let size = Int64.to_int st.Unix.LargeFile.st_size in
      let regular = st.Unix.LargeFile.st_kind = Unix.S_REG in
      let header additions =
        Some
          {
            Tui_feature.file;
            patch = "";
            additions;
            deletions = 0;
            status;
          }
      in
      if regular && size = 0 then header 0
      else if
        (not regular || size <= untracked_patch_cap ())
        && budget.spawns < 128
        && budget.patch_bytes < 10_000_000
        && Unix.gettimeofday () <= budget.deadline
      then begin
        (* vcs.diff untracked: git diff --no-index vs /dev/null,
           so mode/binary/no-newline match the original *)
        budget.spawns <- budget.spawns + 1;
        let _, patch_text, _ =
          Worktree.git_run ~cwd:directory
            [
              "-c"; "core.quotepath=false"; "diff"; "--no-index"; "--patch";
              "--no-ext-diff"; "--no-renames"; "--unified=1000000"; "--";
              "/dev/null"; file;
            ]
        in
        budget.patch_bytes <- budget.patch_bytes + String.length patch_text;
        if patch_text = "" then None
        else
          let additions =
            match Tui_feature.parse_patch patch_text with
            | [ parsed ] -> parsed.Tui_feature.additions
            | _ -> 0
          in
          Some
            {
              Tui_feature.file;
              patch = patch_text;
              additions;
              deletions = 0;
              status;
            }
      end
      else if regular then
        header
          (Option.value (untracked_count_lines budget path size) ~default:0)
      else header 0

let diff_files_of_source ~directory ~mode ?base () =
  (* diff resource error: outside a repository the vcs.diff /
     session.diff load fails, it is not an empty diff *)
  let git_code, _, _ =
    Worktree.git_run ~cwd:directory [ "rev-parse"; "--git-dir" ]
  in
  if git_code <> 0 then ([], Some "Base or diff unavailable")
  else
  let patch args =
    (* core/src/git.ts diffGroup: patch headers have no -z form,
       so core.quotepath=false keeps a non-ASCII path unquoted in
       the diff --git / --- / +++ headers instead of octal-escaped
       ("a/caf\303\251.txt") *)
    let _, stdout, _ =
      Worktree.git_run ~cwd:directory
        ("-c" :: "core.quotepath=false" :: args)
    in
    Tui_feature.parse_patch stdout
  in
  let budget = untracked_budget () in
  let rec untracked_patch files =
    let started = Unix.gettimeofday () in
    let result = untracked_patch_inner files in
    Tui_util.timing_log "diff.untracked" started;
    result
  and untracked_patch_inner files =
    (* untracked files as added patches (vcs.diff untracked) *)
    let status_started = Unix.gettimeofday () in
    let _, porcelain, _ =
      Worktree.git_run ~cwd:directory
        [
          "--no-optional-locks"; "status"; "--porcelain=v1";
          "--untracked-files=all"; "--no-renames"; "-z"; "--"; ".";
        ]
    in
    Tui_util.timing_log "diff.untracked.status" status_started;
    let rows_started = Unix.gettimeofday () in
    let known = Hashtbl.create 64 in
    List.iter
      (fun (f : Tui_feature.diff_file) -> Hashtbl.replace known f.file ())
      files;
    let rows =
      String.split_on_char '\000' porcelain
    |> List.filter_map (fun item ->
           if String.length item >= 4 && String.sub item 0 2 = "??" then
             let file = String.sub item 3 (String.length item - 3) in
             if Hashtbl.mem known file then None
             else untracked_row budget ~directory ~status:"added" file
           else None)
    in
    Tui_util.timing_log "diff.untracked.rows" rows_started;
    rows
  in
  (* git.ts files(): rows sort by file (localeCompare, stable):
     ICU punctuation order puts "a_b" before "a-b", unlike byte
     order on the lowercased names. Keys decode once per row:
     locale_compare per comparison re-decoded both paths, which
     alone cost seconds on a 10k+ row list. *)
  let sort_files files =
    let started = Unix.gettimeofday () in
    let sorted =
      files
      |> List.map
           (fun (f : Tui_feature.diff_file) -> (Fuzzy.locale_key f.file, f))
      |> List.stable_sort (fun (a, _) (b, _) -> Fuzzy.compare_locale_key a b)
      |> List.map snd
    in
    Tui_util.timing_log "diff.sort" started;
    sorted
  in
  (* git.ts track(undefined): no HEAD yet, every status entry
     diffs against /dev/null *)
  let track_no_head () =
    let _, porcelain, _ =
      Worktree.git_run ~cwd:directory
        [
          "--no-optional-locks";
          "status";
          "--porcelain=v1";
          "--untracked-files=all";
          "--no-renames";
          "-z";
          "--";
          ".";
        ]
    in
    String.split_on_char '\000' porcelain
    |> List.filter_map (fun item ->
           if String.length item < 4 then None
           else
             let code = String.sub item 0 2 in
             let file = String.sub item 3 (String.length item - 3) in
             if file = "" then None
             else
               let status =
                 if code = "??" then "added"
                 else if String.contains code 'U' then "modified"
                 else if
                   String.contains code 'A'
                   && not (String.contains code 'D')
                 then "added"
                 else if
                   String.contains code 'D'
                   && not (String.contains code 'A')
                 then "deleted"
                 else "modified"
               in
               untracked_row budget ~directory ~status file)
    |> sort_files
  in
  (* viewer loadBase + vcs.diff: a selected base is used as-is, a
     reported base comes from vcs.base(); either failing to
     merge-base is a load error, and no reported base at all is
     the choose-a-base error (except no HEAD, where base is
     null: branch tracks the working tree, committed is
     unavailable). *)
  let with_base committed =
    let resolved =
      match base with
      | Some ref_ -> `Base (ref_, ref_)
      | None -> (
          match diff_base_of directory with
          | Diff_base_none -> `None
          | Diff_base_error -> `Error
          | Diff_base (name, ref_) -> `Base (name, ref_))
    in
    match resolved with
    | `Error -> ([], Some (Tui_feature.diff_detail_error ()))
    | `None ->
        if committed then ([], Some "Base not reported")
        else (track_no_head (), Some "Base not reported")
    | `Base (name, ref_) -> (
        match diff_merge_base directory ref_ with
        | None ->
            ( [],
              Some
                (Tui_feature.diff_detail_error ~reported:(name, ref_) ()) )
        | Some merge_base ->
            if committed then
              ( sort_files
                  (patch
                     [
                       "diff";
                       "--no-color";
                       "--no-ext-diff";
                       "--no-renames";
                       "-U12";
                       merge_base;
                       "HEAD";
                     ]),
                Some ("vs " ^ name) )
            else
              let files =
                patch
                  [
                    "diff";
                    "--no-color";
                    "--no-ext-diff";
                    "--no-renames";
                    "-U12";
                    merge_base;
                  ]
              in
              ( sort_files (files @ untracked_patch files),
                Some ("vs " ^ name) ))
  in
  match mode with
  | "working" ->
      if diff_has_head directory then
        let files =
          patch
            [
              "diff";
              "--no-color";
              "--no-ext-diff";
              "--no-renames";
              "-U12";
              "HEAD";
            ]
        in
        (sort_files (files @ untracked_patch files), Some "vs HEAD")
      else (track_no_head (), Some "vs HEAD")
  | "committed" -> with_base true
  (* diffs/load.rs: "turn" with a session fetches session.diff
     (turn_diff_files below); without one it falls through to
     the vcs diff, whose mode for Turn is Branch. *)
  | _ -> with_base false

(* diffs/load.rs Turn: session.diff for the latest turn with
   context 12 (VCS_DIFF_CONTEXT_LINES); a failed load shows
   "Diff unavailable" (viewer.rs source_detail). *)
let turn_diff_files ~history ~active ~snapshot () =
  match
    Session_diff.turn ~history ~active ~snapshot ~context:12 ()
  with
  | Ok diffs ->
      ( List.map
          (fun (diff : Tool_edit.file_diff) ->
            {
              Tui_feature.file = diff.file;
              patch = diff.patch;
              additions = diff.additions;
              deletions = diff.deletions;
              status = Tool_edit.status_to_string diff.status;
            })
          diffs,
        None )
  | Error _ -> ([], Some "Diff unavailable")

(* stats page: experimental.session.stats from Jan 1 local,
   tools none. *)
let stats_input_of_store store =
  let now = Unix.localtime (Unix.gettimeofday ()) in
  let jan1 =
    Unix.mktime
      {
        now with
        Unix.tm_mon = 0;
        tm_mday = 1;
        tm_hour = 0;
        tm_min = 0;
        tm_sec = 0;
      }
  in
  let from_ms = fst jan1 *. 1000. in
  let to_ms = Unix.gettimeofday () *. 1000. in
  Tui_feature.stats_of_sessions
    ~load_history:(fun (listed : Session.t) ->
      Session_store.load_uncached store listed.Session.id)
    ~from_ms ~to_ms
    (Session_store.list store ~limit:100000 ())

(* config/index.tsx leader.timeout / v1 leader_timeout:
   Schema.Int > 0, default 2000; invalid values fall back *)
let leader_timeout_of_config config =
  let valid = function
    | Some (Json.Number n) -> (
        match int_of_string_opt n with
        | Some value when value > 0 -> Some value
        | _ -> None)
    | _ -> None
  in
  match
    ( valid (Tui_effects.get_path config [ "leader"; "timeout" ]),
      valid (Tui_effects.get_path config [ "leader_timeout" ]) )
  with
  | Some value, _ | _, Some value -> value
  | None, None -> 2000

(* stats scans every session history twice (stats_lines +
   stats_input) and only the /stats panel reads them, so they
   are opt-in: the full build_data refresh no longer waits on
   them, /stats computes them on its own lane (cli stats_data)
   and refresh_data keeps the last landed values meanwhile. *)
let screens_of_env ?(plugin_lines = []) ?(plugin_infos = [])
    ?(terminal_lines = []) ?(light = false) ?(stats = false)
    ?(diff = false) env =
  let config = Tui_effects.load_config (tui_config_path env.paths) in
  let sessions =
    open_sessions_of_store ~directory:env.directory
      ?project_info:env.project_info
      ?current_id:env.current_session_id
      ~tabs:
        (match env.current_session_id with
         | Some id -> [ id ]
         | None -> [])
      env.store
  in
  (* light = first frame: diff/stats git+store scans land with
     the startup refresh, like the original reactive stores *)
  let timed label f =
    let started = Unix.gettimeofday () in
    let result = f () in
    Tui_util.timing_log label started;
    result
  in
  (* diff-viewer.tsx initialMode: config diffs.source seeds the
     first source (turn only with a session); the remembered
     switch lives in the running state and survives refresh
     (tui_wiring.refresh_data), so no memory pick here. *)
  let diff_source =
    Tui_feature.diff_initial_source
      ?config:
        (match Tui_effects.get_path config [ "diffs"; "source" ] with
         | Some (Json.String value) -> Some value
         | _ -> None)
      ~has_session:(env.current_session_id <> None)
      ()
  in
  (* diff files/lines/branches only feed the /diff panel, so
     they are opt-in like stats: the full build no longer pays
     the workspace git walk on every refresh, /diff computes
     them on its lane and refresh_data keeps the landed rows *)
  let diff_files, diff_source_detail =
    if light || not diff then ([], None)
    else if diff_source = "turn" then
      timed "screens.diff_files" (fun () ->
          match env.current_session_id with
          | Some id -> (
              match Session_store.get env.store id with
              | Some session ->
                  turn_diff_files ~history:(Session.history session)
                    ~active:
                      (match env.deep with
                       | Some deep -> Session_deep.is_active deep id
                       | None -> false)
                    ~snapshot:
                      (Option.bind env.deep Session_deep.snapshot_of)
                    ()
              | None -> ([], Some "Diff unavailable"))
          | None -> ([], Some "Diff unavailable"))
    else
      timed "screens.diff_files" (fun () ->
          git_cached
            ("diff_files:" ^ diff_source ^ ":" ^ env.directory)
            (fun () ->
              diff_files_of_source ~directory:env.directory
                ~mode:diff_source ()))
  in
  let diff_lines =
    if light || not diff then []
    else
      timed "screens.diff_lines" (fun () ->
          git_cached ("diff_lines:" ^ env.directory) (fun () ->
              diff_lines_of ~directory:env.directory))
  in
  let stats_lines =
    if light || not stats then []
    else timed "screens.stats_lines" (fun () -> stats_lines_of env.store)
  in
  let stats_input =
    if light || not stats then None
    else timed "screens.stats_input" (fun () -> Some (stats_input_of_store env.store))
  in
  let diff_branches =
    if light || not diff then []
    else
      timed "screens.diff_branches" (fun () ->
          git_cached ("diff_branches:" ^ env.directory) (fun () ->
              diff_branches_of env.directory))
  in
  let open_projects =
    open_projects_of ?project_info:env.project_info ~directory:env.directory
      sessions
  in
  {
    Tui_screens.default_data with
    home = env.paths.home;
    open_sessions = sessions;
    open_projects;
    open_worktrees =
      (if light then []
       else
         open_projects
         |> List.filter_map (fun (project : Tui_screens.open_project) ->
                match project.project_id with
                | Some id when project.vcs_git ->
                    let directories =
                      git_cached ("worktrees:" ^ project.canonical)
                        (fun () ->
                          let code, stdout, _ =
                            Worktree.git_run ~cwd:project.canonical
                              [ "worktree"; "list"; "--porcelain" ]
                          in
                          if code <> 0 then []
                          else
                            String.split_on_char '\n' stdout
                            |> List.filter_map (fun line ->
                                   if
                                     String.length line > 9
                                     && String.sub line 0 9 = "worktree "
                                   then
                                     Some
                                       (String.trim
                                          (String.sub line 9
                                             (String.length line - 9)))
                                   else None))
                    in
                    Some (id, directories)
                | _ -> None));
    workspace_current_directory = Some env.directory;
    workspace_project_id = Project_id.resolve env.directory;
    highlights_version = env.version;
    pair_load = pair_load_of ~urls:env.server_urls ();
    update_state =
      update_state_async
        {
          fetch = env.fetch_update;
          current = env.version;
          channel = env.channel;
        };
    experiments_config = experiments_config_of config;
    attention = Tui_attention.config_of_json config;
    session_scrollbar =
      (match Tui_effects.get_path config [ "session"; "scrollbar" ] with
       | Some (Json.Bool value) -> value
       | _ -> false);
    mouse_enabled =
      (match Tui_effects.get_path config [ "mouse" ] with
       | Some (Json.Bool value) -> value
       | _ -> true);
    session_thinking_show =
      (match Tui_effects.get_path config [ "session"; "thinking" ] with
       | Some (Json.String "show") -> true
       | _ -> false);
    session_grouping_auto =
      (match Tui_effects.get_path config [ "session"; "grouping" ] with
       | Some (Json.String "none") -> false
       | _ -> true);
    session_verbosity =
      (match Tui_effects.get_path config [ "session"; "verbosity" ] with
       | Some (Json.String ("low" | "medium" | "high" as value)) -> value
       | _ -> "low");
    session_markdown_source =
      (match Tui_effects.get_path config [ "session"; "markdown" ] with
       | Some (Json.String "source") -> true
       | _ -> false);
    session_tps =
      (match Tui_effects.get_path config [ "session"; "tps" ] with
       | Some (Json.Bool value) -> value
       | _ -> true);
    (* rows.ts turnTokens: Boolean(config.debug?.turn_tokens);
       TurnTokenUsage verbose only for the "verbose" literal *)
    debug_turn_tokens =
      (match Tui_effects.get_path config [ "debug"; "turn_tokens" ] with
       | Some (Json.String "verbose") -> "verbose"
       | Some (Json.Bool true) -> "on"
       | _ -> "off");
    session_new_location =
      (match
         Tui_effects.get_path config [ "session"; "new_location" ]
       with
       | Some (Json.String "inherit") -> "inherit"
       | _ -> "launch");
    launch_directory = env.directory;
    experiments_flag_enabled =
      flag_enabled_of ~config ~channel:env.channel;
    experiments_flag_source_env = flag_source_env ~channel:env.channel;
    stash_entries = load_stash ~path:(stash_path env.paths);
    diff_lines;
    plugin_lines;
    stats_lines;
    terminal_lines;
    diff_files;
    diff_source;
    diff_source_detail;
    diff_loading = light || not diff;
    plugin_entries =
      (let targets_of json =
         match Json.find "plugins" json with
         | Some (Json.Array entries) ->
             List.filter_map
               (function
                 | Json.String target -> Some target
                 | Json.Object fields -> (
                     match List.assoc_opt "package" fields with
                     | Some (Json.String target) -> Some target
                     | _ -> None)
                 | _ -> None)
               entries
         | _ -> []
       in
       (* [config] is the decoded cli.json + env content merge
          (load_config), so its plugins already carry the env
          replacement; a schema-invalid env document was dropped
          whole at decode, plugins included. *)
       let targets = targets_of config in
       let enabled id = Plugin.tui_enabled_of_targets targets id in
       Tui_feature.sort_plugin_entries
         (Tui_feature.builtin_plugin_entries
            ~active:
              (List.filter enabled Tui_feature.builtin_tui_plugins)
          @ List.map
              (fun (entry : Tui_feature.plugin_entry) ->
                match entry.id with
                | Some id
                  when entry.runtime = `Tui && entry.status = "active"
                       && not (enabled id) ->
                    { entry with status = "inactive" }
                | _ -> entry)
              (Tui_feature.plugin_entries_of_infos plugin_infos)));
    stats_input;
    keybinds =
      Tui_keybind.resolve
        ~terminal_suspend:(not Platform.is_windows)
        config;
    leader_timeout_ms = leader_timeout_of_config config;
    cursor_style =
      (match Tui_effects.get_path config [ "cursor"; "style" ] with
       | Some (Json.String ("block" | "underline" | "line" | "default" as style)) ->
           style
       | _ -> "block");
    cursor_blinking =
      (match Tui_effects.get_path config [ "cursor"; "blinking" ] with
       | Some (Json.Bool value) -> value
       | _ -> true);
    diff_branches;
    diff_branch_search =
      (fun search ->
        diff_branches_search_result env.directory ~search ~limit:100);
  }

let usage_lines_of_env ?catalog env =
  usage_lines_of ?catalog ~signed_in:env.signed_in
    ~fetch_limits:env.fetch_limits ~tokens:env.tokens ~cost:env.cost
    ~model_name:env.model_name ()

let usage_view_of_env ?catalog env =
  usage_view_of ?catalog ~signed_in:env.signed_in
    ~fetch_limits:env.fetch_limits ~tokens:env.tokens ~cost:env.cost
    ~model_name:env.model_name ()

let settings_stored_of_env env =
  let config = Tui_effects.load_config (tui_config_path env.paths) in
  Tui_effects.stored_lookup config
