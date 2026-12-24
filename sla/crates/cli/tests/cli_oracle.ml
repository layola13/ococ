(* AK2 cli differential oracle driver.

   Parent mode: for each case, build the FIX tree, then fork +
   exec this binary with --case <id> and exactly the case
   environment (fresh process per case, so module refs and
   env presence are exact). Child mode: chdir into the FIX
   cwd, dup2 scripted stdin/stdout/stderr files, run the
   case body against the real lib/cli.ml, and write the
   canonical result block to the result file.

   Canonical block:
     == <id>
     code <n>
     <detail lines from the case body, verbatim>
     stdout <esc>
     stderr <esc>
     clog <esc>            (Cliscript log lines joined by \n)
     fs-begin
     d <relpath>
     f <relpath> <len> <esc content>
     l <relpath> -> <target>
     fs-end
     .. <id>
   esc is OCaml %S quoting; the FIX prefix is normalized to
   $FIX in stdout/stderr/clog/file contents/targets. *)

let fix_root = try Sys.getenv "CLI_FIX" with Not_found -> "/tmp/clifix"
let io_root = fix_root ^ "-io"


let esc s = Printf.sprintf "%S" s

let normalize_ts s =
  let needle = "\"timestamp\":" in
  let nl = String.length needle in
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if !i + nl <= String.length s && String.sub s !i nl = needle then begin
      Buffer.add_string buf needle;
      Buffer.add_char buf '0';
      i := !i + nl;
      while !i < String.length s && s.[!i] >= '0' && s.[!i] <= '9' do incr i done
    end else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

let normalize_debug s =
  let needle = "opencode-debug-" in
  let nl = String.length needle in
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if !i + nl <= String.length s && String.sub s !i nl = needle then begin
      Buffer.add_string buf needle;
      Buffer.add_string buf "TS.log";
      i := !i + nl;
      while !i + 4 <= String.length s && String.sub s !i 4 <> ".log" do incr i done;
      i := !i + 4
    end else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

(* AE12-S1a: a background persist thread can die on a sqlite
   FOREIGN KEY race while the main thread exits; whether its
   uncaught-exception report reaches stderr before process
   exit is timing-dependent. Strip that report (and its
   Called-from lines) from canonical stderr; disclosed in
   tests/GAPS.md. *)
let strip_thread_report s =
  let lines = String.split_on_char '\n' s in
  let rec go acc = function
    | [] -> List.rev acc
    | line :: rest
      when String.length line >= 27
           && String.sub line 0 27 = "Raised by primitive operati" ->
        (* AE12-S7: same background-thread report can also
           reach stderr without its Thread header (only the
           Raised-by + Called-from tail); strip it too. *)
        let rec drop = function
          | l :: r
            when String.length l >= 12
                 && String.sub l 0 12 = "Called from " ->
              drop r
          | r -> r
        in
        go acc (drop rest)
    | line :: rest
      when String.length line > 7
           && String.sub line 0 7 = "Thread "
           && (let rec has i =
                 i + 24 <= String.length line
                 && (String.sub line i 24 = "killed on uncaught excep"
                     || has (i + 1))
               in
               has 0) ->
        let rec drop = function
          | l :: r
            when String.length l >= 12
                 && String.sub l 0 12 = "Called from " ->
              drop r
          | r -> r
        in
        go acc (drop rest)
    | line :: rest -> go (line :: acc) rest
  in
  String.concat "\n" (go [] lines)

(* AE12-S2b: generated ses_/msg_ ids (26 base62 chars) are
   tick/rand-sequence dependent; canonical output reduces
   them to ses_ID/msg_ID on both sides (disclosed). *)
let normalize_ids s =
  let n = String.length s in
  let buf = Buffer.create n in
  let is_id_char c =
    (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z')
    || (c >= 'a' && c <= 'z')
  in
  let rec go i =
    if i >= n then ()
    else if
      i + 30 <= n
      && (String.sub s i 4 = "ses_" || String.sub s i 4 = "msg_")
      && (let rec all j = j >= i + 30 || (is_id_char s.[j] && all (j + 1)) in
          all (i + 4))
    then begin
      Buffer.add_string buf (String.sub s i 4 ^ "ID");
      go (i + 30)
    end
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  go 0;
  Buffer.contents buf

(* AE12-S16: uninstall service rows come from Sys.readdir
   order (filesystem-dependent); canonical output sorts the
   "Stop background service" lines among themselves on both
   sides (disclosed). *)
let normalize_svc_rows s =
  let needle = "Stop background service and persistent terminals:" in
  let contains line =
    let nl = String.length needle and ll = String.length line in
    let rec go i = i + nl <= ll && (String.sub line i nl = needle || go (i + 1)) in
    go 0
  in
  let lines = String.split_on_char '\n' s in
  if not (List.exists contains lines) then s
  else begin
    let rows =
      List.filter contains lines |> List.sort String.compare |> ref
    in
    lines
    |> List.map (fun line ->
           if contains line then begin
             match !rows with
             | r :: rest -> rows := rest; r
             | [] -> line
           end
           else line)
    |> String.concat "\n"
  end

(* AE12-S29: sqrequest searched exe-dir paths are venue
   dependent; collapse the list to $EXE on both sides. *)
let normalize_sqrequest s =
  let needle = " Searched: " in
  let tail = ". Also searched PATH" in
  let find sub start =
    let nl = String.length sub and ll = String.length s in
    let rec go i =
      if i + nl > ll then None
      else if String.sub s i nl = sub then Some i
      else go (i + 1)
    in go start
  in
  match find needle 0 with
  | None -> s
  | Some i ->
      (match find tail (i + String.length needle) with
       | None -> s
       | Some j ->
           String.sub s 0 (i + String.length needle) ^ "$EXE"
           ^ String.sub s j (String.length s - j))

(* AE12-S30: serve --stdio --port 0 prints the ephemeral bound
   port in {"url":"http://HOST:PORT"}; canonical output reduces
   it to $PORT on both sides (disclosed). *)
let normalize_serve_url s =
  let needle = "{\"url\":\"http://" in
  let find sub start =
    let nl = String.length sub and ll = String.length s in
    let rec go i =
      if i + nl > ll then None
      else if String.sub s i nl = sub then Some i
      else go (i + 1)
    in go start
  in
  match find needle 0 with
  | None -> s
  | Some i when i > 0 && s.[i - 1] <> '\n' -> s
  | Some i ->
      let start = i + String.length needle in
      (* port colon: after ']' for [::1], else first colon
         followed by digits (host has no colon otherwise) *)
      let rec colon j =
        if j >= String.length s then None
        else if s.[j] = ']' && j + 2 < String.length s
                && s.[j + 1] = ':'
                && s.[j + 2] >= '0' && s.[j + 2] <= '9'
        then Some (j + 1)
        else if s.[j] = ':' && j + 1 < String.length s
                && s.[j + 1] >= '0' && s.[j + 1] <= '9'
                && (j = start || s.[j - 1] <> ':')
        then Some j
        else colon (j + 1)
      in
      (match colon start with
       | None -> s
       | Some j ->
           let rec digits k =
             if k < String.length s && s.[k] >= '0' && s.[k] <= '9'
             then digits (k + 1) else k
           in
           let k = digits (j + 1) in
           if k + 1 < String.length s && s.[k] = '"' && s.[k + 1] = '}'
           then String.sub s 0 (j + 1) ^ "$PORT"
                ^ String.sub s k (String.length s - k)
           else s)

let normalize s =
  let s =
    normalize_serve_url (normalize_sqrequest (normalize_svc_rows
      (normalize_ids (strip_thread_report (normalize_debug (normalize_ts s))))))
  in
  let fl = String.length fix_root in
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if !i + fl <= String.length s && String.sub s !i fl = fix_root then begin
      Buffer.add_string buf "$FIX";
      i := !i + fl
    end
    else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

(* AE12-S1b tty canonical normalization (both sides, disclosed in
   tests/GAPS.md): a tty stdout frame stream is reduced to the
   terminal enter sequence (bytes before the first hide-cursor),
   the draw count (hide-cursor occurrences), the teardown
   sequence (from the double kitty-pop to the end), and the
   visible text lines (escape sequences stripped, whitespace
   collapsed, duplicates dropped in first-appearance order; the
   rotating placeholder suggestions (Ask anything / shell
   Run a command), slash-menu descriptions and
   the input-box rule length are normalized away). Layout,
   colors, cursor positions and frame bytes are not compared. *)
let find_sub s needle start =
  let nl = String.length needle in
  let rec go i =
    if i + nl > String.length s then -1
    else if String.sub s i nl = needle then i
    else go (i + 1)
  in
  go start

let count_sub s needle =
  let rec go i acc =
    let j = find_sub s needle i in
    if j < 0 then acc else go (j + String.length needle) (acc + 1)
  in
  go 0 0

let strip_escapes s =
  let buf = Buffer.create (String.length s) in
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    if c = '\027' && !i + 1 < n then begin
      let d = s.[!i + 1] in
      if d = '[' then begin
        i := !i + 2;
        while !i < n && not (s.[!i] >= '@' && s.[!i] <= '~') do incr i done;
        if !i < n then incr i;
        Buffer.add_char buf '\n'
      end
      else if d = ']' || d = 'P' || d = '_' then begin
        i := !i + 2;
        let done_ = ref false in
        while !i < n && not !done_ do
          if s.[!i] = '\007' then begin incr i; done_ := true end
          else if s.[!i] = '\027' && !i + 1 < n && s.[!i + 1] = '\\' then begin
            i := !i + 2; done_ := true
          end
          else incr i
        done;
        Buffer.add_char buf '\n'
      end
      else begin
        i := !i + 2;
        Buffer.add_char buf '\n'
      end
    end
    else begin
      Buffer.add_char buf c;
      incr i
    end
  done;
  Buffer.contents buf

let collapse_ws s =
  let buf = Buffer.create (String.length s) in
  let pending_space = ref false in
  String.iter
    (fun c ->
      if c = ' ' || c = '\t' || c = '\r' then begin
        if Buffer.length buf > 0 then pending_space := true
      end
      else begin
        if !pending_space then begin
          Buffer.add_char buf ' ';
          pending_space := false
        end;
        Buffer.add_char buf c
      end)
    s;
  Buffer.contents buf

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let tty_vis_lines s =
  let raw = String.split_on_char '\n' (strip_escapes s) in
  let seen = ref [] in
  let out = ref [] in
  List.iter
    (fun line ->
      let line = collapse_ws line in
      let line =
        if starts_with "Ask anything" line then "Ask anything\xe2\x80\xa6"
        else if starts_with "Run a command" line then "Run a command\xe2\x80\xa6"
        else if starts_with "\xe2\x95\xb9" line then "\xe2\x95\xb9"
        else if starts_with "\xe2\x94\x83 /" line then begin
          match String.index_opt line ' ' with
          | None -> line
          | Some _ ->
              let rec find2 i =
                if i >= String.length line then String.length line
                else if line.[i] = ' ' && i > 4 then i
                else find2 (i + 1)
              in
              String.sub line 0 (find2 0)
        end
        else line
      in
      if line <> "" && not (List.mem line !seen) then begin
        seen := line :: !seen;
        out := line :: !out
      end)
    raw;
  List.rev !out

let tty_normalize s =
  let hide = "\027[?25l" in
  let first = find_sub s hide 0 in
  let enter = if first < 0 then s else String.sub s 0 first in
  let pop = "\027[<u\027[<u" in
  let last = find_sub s pop 0 in
  let exit_seq =
    if last < 0 then "" else String.sub s last (String.length s - last)
  in
  Printf.sprintf "tty frames=%d enter=%S exit=%S vis=%s"
    (count_sub s hide) enter exit_seq
    (String.concat " | " (tty_vis_lines s))

let read_file path =
  try
    let ic = open_in_bin path in
    let len = in_channel_length ic in
    let s = really_input_string ic len in
    close_in ic;
    s
  with _ -> ""

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let rec mkdir_p path =
  if path = "" || path = "/" || path = "." then ()
  else if Sys.file_exists path then ()
  else begin
    mkdir_p (Filename.dirname path);
    try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
  end

let rec rm_rf path =
  (* AE12-S43: lstat-based existence so dangling/loop
     symlinks are unlinked (Sys.file_exists follows
     links and left them, breaking rmdir). *)
  match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
  | None -> ()
  | Some st ->
      (match st.Unix.st_kind with
       | Unix.S_DIR ->
           Array.iter (fun name -> rm_rf (Filename.concat path name)) (Sys.readdir path);
           Unix.rmdir path
       | _ -> Unix.unlink path)

let fs_dump () =
  let lines = ref [] in
  let rec walk rel =
    let abs = if rel = "" then fix_root else Filename.concat fix_root rel in
    match (Unix.lstat abs).Unix.st_kind with
    | Unix.S_DIR ->
        (* AE12-S7: tmp/opencode is created by a background
           thread; its presence at dump time is timing-
           dependent (observed absent in one oracle run of
           root-tty-edit-alt-f), so the dir line is dropped
           on both sides (disclosed). *)
        if rel <> "" && rel <> "tmp/opencode" then
          lines := ("d " ^ rel) :: !lines;
        let names = Sys.readdir abs |> Array.to_list |> List.sort String.compare in
        List.iter (fun n -> walk (if rel = "" then n else rel ^ "/" ^ n)) names
    | Unix.S_LNK ->
        lines := ("l " ^ rel ^ " -> " ^ normalize (Unix.readlink abs)) :: !lines
    | Unix.S_FIFO | Unix.S_SOCK | Unix.S_CHR | Unix.S_BLK ->
        (* AE12-S44: special files are never read (fifo read
           blocks); dump a bare special line, mirrored by the
           SLA harness kind=3 line. *)
        lines := ("s " ^ rel) :: !lines
    | _ ->
        let is_db =
          Filename.check_suffix rel ".db" || Filename.check_suffix rel ".db-wal"
          || Filename.check_suffix rel ".db-shm"
        in
        let is_cache =
          let prefix = "home/.cache/opencode/" in
          String.length rel >= String.length prefix
          && String.sub rel 0 (String.length prefix) = prefix
        in
        let base = Filename.basename rel in
        let is_debug_log =
          String.length base > 15
          && String.sub base 0 15 = "opencode-debug-"
          && Filename.check_suffix base ".log"
        in
        let rel =
          if is_debug_log then
            Filename.concat (Filename.dirname rel) "opencode-debug-TS.log"
          else rel
        in
        (* AE12-S1a: bundled-catalog background decode artifacts
           (gzip subprocess temp files + decoded marshal cache);
           presence depends on thread timing vs process exit, so
           the fs dump drops them on both sides (disclosed). *)
        let is_catalog_artifact =
          let base = Filename.basename rel in
          (String.length base > 14
           && String.sub base 0 14 = "catalog-fetch-"
           && Filename.check_suffix base ".tmp")
          || (String.length base > 16
              && String.sub base 0 16 = "catalog-decoded-"
              && Filename.check_suffix base ".marshal")
        in
        (* AE12-S1a: sqlite wal/shm sidecars are checkpoint-
           timing artifacts (present only when close raced the
           dump); dropped on both sides, disclosed. *)
        let is_db_sidecar =
          Filename.check_suffix rel ".db-wal"
          || Filename.check_suffix rel ".db-shm"
        in
        if is_catalog_artifact || is_db_sidecar then ()
        else if (Unix.lstat abs).Unix.st_size > 1048576 then
          (* AE12-S45: sparse/large regular files dump size
             only, never content (existing f-lines max 1550B,
             threshold perturbs no old case); mirrored by the
             SLA harness kind=4 line. *)
          lines :=
            Printf.sprintf "f %s %d sparse" rel
              (Unix.lstat abs).Unix.st_size
            :: !lines
        else if is_db then lines := ("f " ^ rel ^ " db") :: !lines
        else if is_cache then lines := ("f " ^ rel ^ " cache") :: !lines
        else if is_debug_log then lines := ("f " ^ rel ^ " debuglog") :: !lines
        else begin
          let content = read_file abs in
          lines :=
            Printf.sprintf "f %s %d %s" rel (String.length content)
              (esc (normalize content))
            :: !lines
        end
  in
  (try walk "" with _ -> ());
  List.rev !lines

let run_case id =
  let setup = List.assoc id Oracle_cases.setups in
  let body = List.assoc id Oracle_cases.bodies in
  Cliscript.reset ();
  Cliscript.http_scripts := [];
  Cliscript.fix_root := fix_root;
  (* AE12-S1b: tty cases carry OPENCODE_CLI_TTY=1 in the case
     env; the scripted terminal then reports isatty=true for
     stdin/stdout/stderr and the keystroke script is the case
     stdin file (reader reads it raw, EOF -> `End). *)
  if List.assoc_opt "OPENCODE_CLI_TTY" setup.Oracle_cases.env = Some "1"
  then Cliscript.is_tty := true;
  (* AE12-S2a: root-drive cases script local discovery answers
     via OPENCODE_CLI_DISCOVERY; absent key keeps the S1a
     surface (no scripted response = failed poll). The SLA
     harness mirrors the same env key in cl_root_drive. *)
  (match List.assoc_opt "OPENCODE_CLI_DISCOVERY" setup.Oracle_cases.env with
   | None -> ()
   | Some mode ->
       (* curl -fsSL shape: raw stdout is the body alone, and
          an HTTP error status exits 22 with no body. *)
       let script status body : Cliscript.http_script =
         { raw = Some (if status >= 400 then "" else body); status;
           headers = []; body;
           exit_code = (if status >= 400 then 22 else 0);
           stderr = ""; spawn_error = None }
       in
       let add method_ url status body =
         Cliscript.http_scripts :=
           !Cliscript.http_scripts @ [ ((method_, url), script status body) ]
       in
       (match mode with
        | "ollama" ->
            add "GET" "http://127.0.0.1:11434/api/tags" 200
              "{\"models\":[{\"name\":\"llama3.1:8b\",\"model\":\"llama3.1:8b\",\"details\":{\"family\":\"llama\"}}]}";
            add "POST" "http://127.0.0.1:11434/api/show" 200
              "{\"capabilities\":[\"completion\",\"tools\"],\"model_info\":{\"llama.context_length\":131072},\"details\":{\"family\":\"llama\"}}"
        | "ollama500" ->
            add "GET" "http://127.0.0.1:11434/api/tags" 500 "boom"
        | "ollama-empty" ->
            add "GET" "http://127.0.0.1:11434/api/tags" 200 "{\"models\":[]}"
        | "lmstudio" ->
            add "GET" "http://127.0.0.1:1234/api/v1/models" 200
              "{\"models\":[{\"type\":\"llm\",\"key\":\"qwen2.5-7b\",\"display_name\":\"Qwen2.5 7B\",\"architecture\":\"qwen2\",\"max_context_length\":32768,\"capabilities\":{\"trained_for_tool_use\":true,\"vision\":false}}]}"
        | "vllm" ->
            add "GET" "http://127.0.0.1:8000/v1/models" 200
              "{\"data\":[{\"id\":\"meta-llama/Llama-3.1-8B\",\"owned_by\":\"vllm\",\"max_model_len\":131072}]}"
        | _ -> ()));
  (* AE12-S2b/S13: root-remote and api/reload cases script the remote
     server_endpoint success surface via OPENCODE_CLI_REMOTE;
     the case argv carries --server https://remote.test:4096
     so health + remote_request all ride the scripted
     Http_engine (no DNS/real network; http:// real-socket
     health excluded, disclosed). Script keys use ses_ID for
     generated session ids; poll bodies carry %MSGID% for
     the prompt message id template. The SLA harness mirrors
     the same env key in cl_cmd_root/cl_root_remote_drive. *)
  (match List.assoc_opt "OPENCODE_CLI_REMOTE" setup.Oracle_cases.env with
   | None -> ()
   | Some mode ->
       let base = "https://remote.test:4096" in
       let script status body : Cliscript.http_script =
         { raw = None; status; headers = []; body;
           exit_code = 0; stderr = ""; spawn_error = None }
       in
       let add method_ url status body =
         Cliscript.http_scripts :=
           !Cliscript.http_scripts @ [ ((method_, url), script status body) ]
       in
       let seed_url =
         base ^ "/api/session?limit=100&order=desc&directory="
         ^ "%2Ftmp%2Fclifix%2Fcwd"
       in
       let ensure_url = base ^ "/api/session/ses_ID" in
       let prompt_url = ensure_url ^ "/prompt" in
       let poll_url = ensure_url ^ "/message?limit=200&order=asc" in
       let poll_ok outcome extra =
         "[{\"id\":\"%MSGID%\",\"type\":\"user\"},"
         ^ "{\"id\":\"msg_reply1\",\"type\":\"assistant\","
         ^ "\"content\":[{\"type\":\"text\",\"text\":\"hi\"}]},"
         ^ "{\"id\":\"msg_idle1\",\"type\":\"idle\",\"outcome\":\""
         ^ outcome ^ "\"" ^ extra ^ "}]"
       in
       let drive_existing () =
         add "GET" ensure_url 200 "{}";
         add "POST" prompt_url 200 "{}";
         add "GET" poll_url 200 (poll_ok "succeeded" "")
       in
       (match mode with
        | "health-noversion" ->
            add "GET" (base ^ "/api/info") 200 "{\"name\":\"x\"}"
        | "health-401" ->
            add "GET" (base ^ "/api/info") 401
              "{\"name\":\"Unauthorized\",\"data\":{\"message\":\"bad password\"}}"
        | _ ->
            add "GET" (base ^ "/api/info") 200 "{\"version\":\"1.0.0\"}";
            if mode = "seed-rows-continue" then
              add "GET" seed_url 200
                "[{\"id\":\"ses_seed0000000000000000000001\",\"title\":\"Seed\",\"time\":{\"created\":1700000000000,\"updated\":1700000000000}}]"
            else if
              (String.length mode >= 8 && String.sub mode 0 8 = "session-")
              || (String.length mode >= 14
                  && String.sub mode 0 14 = "sesexp-picker-")
            then
              (* AE12-S38: session list --server scripts its own
                 /api/session response; the seed script on the
                 same limit=100 URL would shadow it (first
                 match wins), so skip the seed for session-*. *)
              ()
            else add "GET" seed_url 200 "[]";
            (match mode with
             | "exit" -> ()
             | "prompt-create" | "nomodel-prompt" ->
                 add "GET" ensure_url 404 "{}";
                 add "POST" (base ^ "/api/session") 200 "{}";
                 add "POST" prompt_url 200 "{}";
                 add "GET" poll_url 200 (poll_ok "succeeded" "")
             | "two-prompts" ->
                 drive_existing ();
                 drive_existing ()
             | "idle-error" ->
                 add "GET" ensure_url 200 "{}";
                 add "POST" prompt_url 200 "{}";
                 add "GET" poll_url 200
                   (poll_ok "failed" ",\"error\":{\"message\":\"boom remote\"}")
             | "idle-cancelled" ->
                 add "GET" ensure_url 200 "{}";
                 add "POST" prompt_url 200 "{}";
                 add "GET" poll_url 200 (poll_ok "cancelled" "")
             | "prompt-500" ->
                 add "GET" ensure_url 200 "{}";
                 add "POST" prompt_url 500 "{}"
             | "ensure-create-500" ->
                 add "GET" ensure_url 404 "{}";
                 add "POST" (base ^ "/api/session") 500 "{}"
             | "poll-retry" ->
                 add "GET" ensure_url 200 "{}";
                 add "POST" prompt_url 200 "{}";
                 add "GET" poll_url 500 "{}";
                 add "GET" poll_url 200 (poll_ok "succeeded" "")
             | "api-ok" ->
                 add "GET" (base ^ "/api/info") 200 "{\"ok\":true}";
                 add "POST" (base ^ "/api/session") 200
                   "{\"created\":true}";
                 add "PUT" (base ^ "/api/session/ses_x") 200
                   "{\"updated\":true}";
                 add "HEAD" (base ^ "/api/info") 200 ""
             | "api-500" ->
                 add "DELETE" (base ^ "/api/session/ses_x") 500
                   "{\"error\":\"boom\"}"
             | "api-op" ->
                 add "GET" (base ^ "/openapi.json") 200
                   "{\"paths\":{\"/api/session/{id}\":{\"get\":{\"operationId\":\"getSession\"}}}}";
                 add "GET" (base ^ "/api/session/ses_1?q=a%20b") 200
                   "{\"id\":\"ses_1\"}"
             | "api-openapi-500" ->
                 add "GET" (base ^ "/openapi.json") 500 "boom"
             | "reload-ok" ->
                 add "POST" (base ^ "/api/location/reload") 204 ""
             | "reload-500" ->
                 add "POST" (base ^ "/api/location/reload") 500 "{}"
             | "heap-ok" ->
                 add "POST" (base ^ "/api/debug/heap-dump") 200 "{\"path\":\"/tmp/heap.heapsnapshot\"}"
             | "heap-dir" ->
                 add "POST" (base ^ "/api/debug/heap-dump?directory=%2Ftmp%2Fclifix%2Fcwd%2Fsub%20dir") 200 "{\"path\":\"/tmp/clifix/cwd/sub dir/heap.heapsnapshot\"}"
             | "heap-ignored" ->
                 add "POST" (base ^ "/api/debug/heap-dump?directory=%2Ftmp%2Fclifix%2Fcwd%2Fsub%20dir") 200 "{\"path\":\"/elsewhere/heap.heapsnapshot\"}"
             | "heap-404" ->
                 add "POST" (base ^ "/api/debug/heap-dump") 404 "{}"
             | "heap-500" ->
                 add "POST" (base ^ "/api/debug/heap-dump") 500 "{\"message\":\"boom heap\"}"
             | "heap-bad" ->
                 add "POST" (base ^ "/api/debug/heap-dump") 200 "not json"
             | "machine-list-empty" ->
                 add "GET" (base ^ "/api/experimental/machine") 200 "{\"data\":[]}"
             | "machine-list-rows" ->
                 add "GET" (base ^ "/api/experimental/machine") 200 "{\"data\":[{\"id\":\"box1\",\"status\":{\"type\":\"online\",\"os\":\"linux\",\"arch\":\"x64\",\"version\":\"1.2.3\",\"connection\":{\"type\":\"url\"}}},{\"id\":\"box2\",\"status\":{\"type\":\"offline\"}},{\"id\":\"box3\",\"status\":{\"type\":\"unpaired\"}},{\"id\":\"box4\",\"status\":{\"type\":\"incompatible\",\"reason\":{\"type\":\"protocol-mismatch\",\"worker\":1,\"server\":2}}}]}"
             | "machine-add-url" ->
                 add "POST" (base ^ "/api/experimental/machine") 200 "{\"data\":{\"name\":\"box1\",\"join\":\"join-aaa\",\"expires\":1700003600000,\"reach\":[{\"type\":\"url\",\"url\":\"wss://example.com:4096/api/experimental/machine/link\"}]}}"
             | "machine-add-info" ->
                 add "GET" (base ^ "/api/info") 200 "{\"version\":\"1.0.0\",\"urls\":[\"https://example.com:4096\",\"http://127.0.0.1:4096\"]}";
                 add "POST" (base ^ "/api/experimental/machine") 200 "{\"data\":{\"name\":\"box1\",\"join\":\"join-bbb\",\"expires\":1700003600000,\"reach\":[{\"type\":\"url\",\"url\":\"wss://example.com:4096/api/experimental/machine/link\"}]}}"
             | "machine-add-replace" ->
                 add "POST" (base ^ "/api/experimental/machine") 200 "{\"data\":{\"name\":\"box1\",\"join\":\"join-ccc\",\"expires\":1700003600000,\"reach\":[{\"type\":\"url\",\"url\":\"wss://example.com:4096/api/experimental/machine/link\"}]}}"
             | "machine-add-conflict" ->
                 add "POST" (base ^ "/api/experimental/machine") 409 "{\"_tag\":\"ConflictError\",\"message\":\"already paired\",\"resource\":\"box1\"}"
             | "machine-remove-ok" ->
                 add "DELETE" (base ^ "/api/experimental/machine/box1") 204 ""
             | "machine-remove-404" ->
                 add "DELETE" (base ^ "/api/experimental/machine/box1") 404 "{\"_tag\":\"MachineNotFoundError\",\"message\":\"not found\",\"machine\":\"box1\"}"
             | "machine-update-name" ->
                 add "POST" (base ^ "/api/experimental/machine/box1/update") 200 "{\"data\":{\"machine\":\"box1\",\"version\":\"1.2.3\",\"state\":\"restarting\"}}"
             | "machine-update-to-force" ->
                 add "POST" (base ^ "/api/experimental/machine/box1/update") 200 "{\"data\":{\"machine\":\"box1\",\"version\":\"9.9.9\",\"state\":\"draining\",\"runningProcesses\":2,\"activeForwards\":1}}"
             | "machine-update-all" ->
                 add "GET" (base ^ "/api/experimental/machine") 200 "{\"data\":[{\"id\":\"box1\",\"status\":{\"type\":\"online\",\"os\":\"linux\",\"arch\":\"x64\",\"version\":\"1.2.3\"}},{\"id\":\"box2\",\"status\":{\"type\":\"offline\"}}]}";
                 add "POST" (base ^ "/api/experimental/machine/box1/update") 200 "{\"data\":{\"machine\":\"box1\",\"version\":\"1.2.3\",\"state\":\"up-to-date\"}}"
             | "machine-forbidden" ->
                 add "GET" (base ^ "/api/experimental/machine") 403 "{\"_tag\":\"ForbiddenError\",\"message\":\"disabled\"}"
             | "machine-unexpected" ->
                 add "GET" (base ^ "/api/experimental/machine") 200 "{\"data\":{}}"
             | "models-ok" ->
                 add "GET" (base ^ "/api/model") 200
                   "{\"data\":[{\"providerID\":\"zeta\",\"id\":\"b-model\"},{\"providerID\":\"acme\",\"id\":\"m1\"},{\"providerID\":\"zeta\",\"id\":\"b-model\"},{\"id\":\"no-provider\"},{\"providerID\":\"acme\"},{\"providerID\":7,\"id\":\"bad-type\"},{\"providerID\":\"acme\",\"id\":\"a-model\"},\"junk\",42]}"
             | "models-array" ->
                 add "GET" (base ^ "/api/model") 200
                   "[{\"providerID\":\"openai\",\"id\":\"gpt-x\"},{\"providerID\":\"anthropic\",\"id\":\"claude-y\"}]"
             | "models-sort" ->
                 add "GET" (base ^ "/api/model") 200
                   "[{\"providerID\":\"acme\",\"id\":\"a/b\"},{\"providerID\":\"acme\",\"id\":\"a-b\"},{\"providerID\":\"acme\",\"id\":\"A1\"},{\"providerID\":\"Acme\",\"id\":\"z9\"}]"
             | "models-empty-array" ->
                 add "GET" (base ^ "/api/model") 200 "[]"
             | "models-empty-body" ->
                 add "GET" (base ^ "/api/model") 200 ""
             | "models-object" ->
                 add "GET" (base ^ "/api/model") 200 "{\"x\":1}"
             | "models-data-object" ->
                 add "GET" (base ^ "/api/model") 200 "{\"data\":{}}"
             | "models-500" ->
                 add "GET" (base ^ "/api/model") 500
                   "{\"message\":\"boom models\"}"
             | "models-500-nomsg" ->
                 add "GET" (base ^ "/api/model") 500 "{}"
             | "models-badjson" ->
                 add "GET" (base ^ "/api/model") 200 "not json"
             | "auth-ok" ->
                 add "GET" (base ^ "/api/integration") 200
                   "{\"data\":[{\"id\":\"zeta\",\"name\":\"Zeta Long Name\",\"connections\":[{\"type\":\"credential\",\"id\":\"cred1\",\"label\":\"Work Key\",\"method\":\"key\"},{\"type\":\"env\",\"name\":\"ZETA_KEY\"},{\"type\":\"credential\",\"id\":\"credX\",\"label\":\"No Method\"},{\"type\":\"env\"},{\"type\":\"oauth\",\"name\":\"x\"},\"junk\"]},{\"id\":\"acme\",\"name\":\"Acme\",\"connections\":[{\"type\":\"env\",\"name\":\"ACME_KEY\"},{\"type\":\"credential\",\"id\":\"cred2\",\"label\":\"Personal\",\"method\":\"oauth\"}]},{\"id\":\"noconn\",\"name\":\"No Conn\",\"connections\":[]},{\"id\":\"noname\",\"connections\":[{\"type\":\"env\",\"name\":\"X_KEY\"}]},{\"id\":7,\"name\":\"Bad Id\",\"connections\":[{\"type\":\"env\",\"name\":\"Y_KEY\"}]},\"junk\",42,{\"id\":\"acme\",\"name\":\"Acme\",\"connections\":[{\"type\":\"env\",\"name\":\"ACME_KEY\"}]},{\"id\":\"badconn\",\"name\":\"Bad Conn\",\"connections\":\"nope\"},{\"id\":\"emptyconn\",\"name\":\"Empty Conn\",\"connections\":[{\"type\":\"env\"}]}]}"
             | "auth-array" ->
                 add "GET" (base ^ "/api/integration") 200
                   "[{\"id\":\"openai\",\"name\":\"OpenAI\",\"connections\":[{\"type\":\"env\",\"name\":\"OPENAI_API_KEY\"}]},{\"id\":\"anthropic\",\"name\":\"Anthropic\",\"connections\":[{\"type\":\"credential\",\"id\":\"credA\",\"label\":\"Main\",\"method\":\"key\"}]}]"
             | "auth-empty-array" ->
                 add "GET" (base ^ "/api/integration") 200 "[]"
             | "auth-empty-body" ->
                 add "GET" (base ^ "/api/integration") 200 ""
             | "auth-object" ->
                 add "GET" (base ^ "/api/integration") 200 "{\"x\":1}"
             | "auth-data-object" ->
                 add "GET" (base ^ "/api/integration") 200 "{\"data\":{}}"
             | "auth-500" ->
                 add "GET" (base ^ "/api/integration") 500
                   "{\"message\":\"boom auth\"}"
             | "auth-500-nomsg" ->
                 add "GET" (base ^ "/api/integration") 500 "{}"
             | "auth-badjson" ->
                 add "GET" (base ^ "/api/integration") 200 "not json"
             | "mcp-ok" ->
                 add "GET" (base ^ "/api/mcp") 200 "{\"data\":[{\"name\":\"zeta\",\"title\":\"Zeta\",\"status\":{\"status\":\"connected\"}},{\"name\":\"acme\",\"status\":{\"status\":\"failed\",\"error\":\"boom conn\"}},{\"name\":\"authy\",\"status\":{\"status\":\"needs_auth\",\"error\":\"login first\"}},{\"name\":\"off\",\"status\":{\"status\":\"disabled\"}},{\"name\":\"pend\",\"status\":{\"status\":\"weird\"}},{\"name\":\"strconn\",\"status\":\"connected\"},{\"name\":\"strdis\",\"status\":\"disabled\"},{\"name\":\"strfail\",\"status\":\"failed\"},{\"name\":\"noerr\",\"status\":{\"status\":\"failed\"}},{\"name\":\"nostat\"},{\"name\":7,\"status\":\"connected\"},{\"status\":\"connected\"},\"junk\",42,{\"name\":\"acme\",\"status\":{\"status\":\"connected\"}}]}"
             | "mcp-array" ->
                 add "GET" (base ^ "/api/mcp") 200 "[{\"name\":\"openai\",\"status\":\"connected\"},{\"name\":\"anthropic\",\"status\":{\"status\":\"needs_auth\"}}]"
             | "mcp-empty-array" ->
                 add "GET" (base ^ "/api/mcp") 200 "[]"
             | "mcp-empty-body" ->
                 add "GET" (base ^ "/api/mcp") 200 ""
             | "mcp-object" ->
                 add "GET" (base ^ "/api/mcp") 200 "{\"x\":1}"
             | "mcp-data-object" ->
                 add "GET" (base ^ "/api/mcp") 200 "{\"data\":{}}"
             | "mcp-500" ->
                 add "GET" (base ^ "/api/mcp") 500 "{\"message\":\"boom mcp\"}"
             | "mcp-500-nomsg" ->
                 add "GET" (base ^ "/api/mcp") 500 "{}"
             | "mcp-badjson" ->
                 add "GET" (base ^ "/api/mcp") 200 "not json"
             | "plugin-ok" ->
                 add "GET" (base ^ "/api/plugin") 200 "{\"data\":[{\"id\":\"zeta\",\"source\":{\"type\":\"package\",\"target\":\"zeta-pkg\",\"version\":\"1.2.3\"}},{\"id\":\"acme\",\"source\":{\"type\":\"local\",\"path\":\"/opt/acme\"}},{\"id\":\"sdkplug\",\"source\":{\"type\":\"sdk\"}},{\"id\":\"core\",\"source\":{\"type\":\"builtin\"}},{\"id\":\"weird\",\"source\":{\"type\":\"mystery\"}},{\"id\":\"nosrc\"},{\"id\":\"strsrc\",\"source\":\"package\"},{\"source\":{\"type\":\"package\",\"target\":\"noid-pkg\"}},{\"id\":7,\"source\":{\"type\":\"local\",\"path\":\"/opt/badid\"}},{\"id\":\"noversion\",\"source\":{\"type\":\"package\",\"target\":\"nv-pkg\"}},{\"id\":\"notarget\",\"source\":{\"type\":\"package\",\"version\":\"2.0.0\"}},{\"id\":\"nopath\",\"source\":{\"type\":\"local\"}},{\"id\":\"hexver\",\"source\":{\"type\":\"package\",\"target\":\"hex-pkg\",\"version\":\"0123456789abcdef0123456789abcdef01234567\"}},\"junk\",42,{\"id\":\"acme\",\"source\":{\"type\":\"local\",\"path\":\"/opt/acme\"}}]}"
             | "plugin-array" ->
                 add "GET" (base ^ "/api/plugin") 200 "[{\"id\":\"openai\",\"source\":{\"type\":\"package\",\"target\":\"openai-pkg\",\"version\":\"3.0.0\"}},{\"id\":\"anthropic\",\"source\":{\"type\":\"sdk\"}}]"
             | "plugin-empty-array" ->
                 add "GET" (base ^ "/api/plugin") 200 "[]"
             | "plugin-empty-body" ->
                 add "GET" (base ^ "/api/plugin") 200 ""
             | "plugin-object" ->
                 add "GET" (base ^ "/api/plugin") 200 "{\"x\":1}"
             | "plugin-data-object" ->
                 add "GET" (base ^ "/api/plugin") 200 "{\"data\":{}}"
             | "plugin-500" ->
                 add "GET" (base ^ "/api/plugin") 500 "{\"message\":\"boom plugin\"}"
             | "plugin-500-nomsg" ->
                 add "GET" (base ^ "/api/plugin") 500 "{}"
             | "plugin-badjson" ->
                 add "GET" (base ^ "/api/plugin") 200 "not json"
             | "session-ok" ->
                 add "GET" seed_url 200
                   "{\"data\":[{\"id\":\"ses_zeta\",\"title\":\"Zeta\\tTitle\\nLine\\rEnd\",\"projectID\":\"proj1\",\"location\":{\"directory\":\"/work/zeta\"},\"time\":{\"created\":1700000000000,\"updated\":1700003600000}},{\"id\":\"ses_acme\",\"time\":{\"created\":0,\"updated\":43200000}},{\"id\":\"ses_notime\",\"title\":\"No Time\"},{\"id\":\"ses_partial\",\"title\":\"Partial\",\"time\":{\"created\":86400000}},{\"id\":\"ses_badtime\",\"title\":\"Bad Time\",\"time\":{\"created\":\"x\",\"updated\":1.5}},{\"title\":\"noid\"},{\"id\":7},\"junk\",42,{\"id\":\"ses_acme\",\"title\":\"Dup\",\"projectID\":7,\"location\":\"x\",\"time\":{\"created\":1704067200000,\"updated\":1704067200000}},{\"id\":\"ses_locbad\",\"title\":\"\",\"location\":{\"directory\":7},\"time\":{\"created\":1704153600000,\"updated\":1704153600000}}]}"
             | "session-array" ->
                 add "GET" seed_url 200
                   "[{\"id\":\"ses_openai\",\"title\":\"OpenAI\",\"time\":{\"created\":1700000000000,\"updated\":1700000000000}},{\"id\":\"ses_anthropic\",\"title\":\"Anthropic\",\"projectID\":\"proj2\",\"location\":{\"directory\":\"/work/anthropic\"},\"time\":{\"created\":1699900000000,\"updated\":1699990000000}}]"
             | "session-empty-array" -> add "GET" seed_url 200 "[]"
             | "session-empty-body" -> add "GET" seed_url 200 ""
             | "session-object" -> add "GET" seed_url 200 "{\"x\":1}"
             | "session-data-object" ->
                 add "GET" seed_url 200 "{\"data\":{}}"
             | "session-500" ->
                 add "GET" seed_url 500 "{\"message\":\"boom session\"}"
             | "session-500-nomsg" -> add "GET" seed_url 500 "{}"
             | "session-badjson" -> add "GET" seed_url 200 "not json"
             | "session-unscripted" -> ()
             | "session-limit5" ->
                 add "GET"
                   (base
                    ^ "/api/session?limit=5&order=desc&directory="
                    ^ "%2Ftmp%2Fclifix%2Fcwd")
                   200
                   "[{\"id\":\"ses_five\",\"title\":\"Five\",\"time\":{\"created\":1700000000000,\"updated\":1700000000000}}]"
             | "sesdel-ok204" ->
                 add "DELETE" (base ^ "/api/session/ses_abc123") 204 ""
             | "sesdel-ok200" ->
                 add "DELETE" (base ^ "/api/session/ses_abc123") 200 "{}"
             | "sesdel-404" ->
                 add "DELETE" (base ^ "/api/session/ses_abc123") 404
                   "{\"message\":\"gone\"}"
             | "sesdel-500" ->
                 add "DELETE" (base ^ "/api/session/ses_abc123") 500
                   "{\"message\":\"boom delete\"}"
             | "sesdel-500-nomsg" ->
                 add "DELETE" (base ^ "/api/session/ses_abc123") 500 "{}"
             | "sesdel-unscripted" -> ()
             | "sesexp-ok" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   200
                   "{\"data\":{\"info\":{\"id\":\"ses_abc123\",\"title\":\"Export Title\",\"projectID\":\"proj1\",\"directory\":\"/work/x\",\"time\":{\"created\":1700000000000,\"updated\":1700003600000}},\"messages\":[{\"info\":{\"id\":\"msg_1\",\"role\":\"user\"},\"parts\":[{\"type\":\"text\",\"text\":\"hello\"}]},{\"info\":{\"id\":\"msg_2\",\"role\":\"assistant\"},\"parts\":[{\"type\":\"text\",\"text\":\"hi there\"}]}]}}"
             | "sesexp-bare" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   200
                   "{\"info\":{\"id\":\"ses_abc123\",\"title\":\"Bare\",\"cost\":1.25,\"archived\":false,\"parentID\":null},\"messages\":[],\"extra\":{\"nested\":[1,2.5,\"three\",true,null]}}"
             | "sesexp-sanitize" ->
                 add "GET"
                   (base
                    ^ "/api/experimental/session/ses_abc123/export?sanitize=true")
                   200
                   "{\"data\":{\"info\":{\"id\":\"ses_abc123\",\"title\":\"[sanitized]\"},\"messages\":[]}}"
             | "sesexp-array" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   200 "[1,\"two\",{\"x\":true}]"
             | "sesexp-empty-body" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   200 ""
             | "sesexp-404" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   404 "{\"message\":\"gone export\"}"
             | "sesexp-500" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   500 "{\"message\":\"boom export\"}"
             | "sesexp-500-nomsg" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   500 "{}"
             | "sesexp-badjson" ->
                 add "GET"
                   (base ^ "/api/experimental/session/ses_abc123/export")
                   200 "not json"
             | "sesexp-unscripted" -> ()
             | "sesexp-picker-rows" ->
                 add "GET" seed_url 200
                   "{\"data\":[{\"id\":\"ses_zeta\",\"title\":\"Zeta\",\"time\":{\"created\":1700000000000,\"updated\":1700003600000}},{\"id\":\"ses_acme\",\"time\":{\"created\":0,\"updated\":43200000}},{\"title\":\"noid\"},{\"id\":7},\"junk\"]}"
             | "sesexp-picker-empty" -> add "GET" seed_url 200 "[]"
             | "sesexp-picker-500" ->
                 add "GET" seed_url 500 "{\"message\":\"boom picker\"}"
             | "sesexp-picker-badjson" ->
                 add "GET" seed_url 200 "not json"
             | "stats-ok" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=summary&to=1700000002001&from=1672531200000") 200
                   "{\"data\":{\"range\":{\"from\":1672531200000,\"to\":1700000002001},\"sessions\":12,\"subagents\":3,\"prompts\":40,\"steps\":123,\"tokens\":{\"input\":100000,\"output\":20000,\"reasoning\":5000,\"cache\":{\"read\":30000,\"write\":4000}},\"cost\":1.25,\"tools\":{\"mode\":\"summary\",\"totals\":{\"calls\":50,\"succeeded\":45,\"failed\":3,\"unfinished\":2}},\"activeDays\":20,\"streak\":5,\"activity\":[{\"date\":\"2023-11-13\",\"steps\":10},{\"date\":\"2023-11-14\",\"steps\":25}],\"models\":[{\"model\":{\"id\":\"gpt-x\",\"providerID\":\"openai\",\"variant\":\"high\"},\"steps\":80,\"tokens\":{\"input\":60000,\"output\":12000,\"reasoning\":3000,\"cache\":{\"read\":20000,\"write\":2500}},\"cost\":0.75},{\"model\":{\"id\":\"claude-y\",\"providerID\":\"anthropic\"},\"steps\":43,\"tokens\":{\"input\":40000,\"output\":8000,\"reasoning\":2000,\"cache\":{\"read\":10000,\"write\":1500}},\"cost\":0.5}]}}"
             | "stats-detail" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=detail&to=1700000002001&from=1672531200000") 200
                   "{\"range\":{\"from\":1672531200000,\"to\":1700000002001},\"sessions\":12,\"subagents\":3,\"prompts\":40,\"steps\":123,\"tokens\":{\"input\":100000,\"output\":20000,\"reasoning\":5000,\"cache\":{\"read\":30000,\"write\":4000}},\"cost\":1.25,\"tools\":{\"mode\":\"detail\",\"totals\":{\"calls\":50,\"succeeded\":45,\"failed\":3,\"unfinished\":2},\"usage\":[{\"name\":\"bash\",\"calls\":30,\"succeeded\":27,\"failed\":2,\"unfinished\":1,\"durationP50\":12.5},{\"name\":\"read\",\"calls\":20,\"succeeded\":18,\"failed\":1,\"unfinished\":1}]},\"activeDays\":20,\"streak\":5,\"activity\":[{\"date\":\"2023-11-13\",\"steps\":10},{\"date\":\"2023-11-14\",\"steps\":25}],\"models\":[{\"model\":{\"id\":\"gpt-x\",\"providerID\":\"openai\",\"variant\":\"high\"},\"steps\":80,\"tokens\":{\"input\":60000,\"output\":12000,\"reasoning\":3000,\"cache\":{\"read\":20000,\"write\":2500}},\"cost\":0.75}]}"
             | "stats-500" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=summary&to=1700000002001&from=1672531200000") 500
                   "{\"message\":\"boom stats\"}"
             | "stats-500-nomsg" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=summary&to=1700000002001&from=1672531200000") 500 "{}"
             | "stats-badjson" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=summary&to=1700000002001&from=1672531200000") 200 "not json"
             | "stats-empty" ->
                 add "GET" (base ^ "/api/experimental/session/stats?tools=summary&to=1700000002001&from=1672531200000") 200 ""
             | mode when String.length mode >= 10
                         && String.sub mode 0 10 = "runremote-" ->
                 (* AE12-S42a: run --server scripted drive.
                    Session ids are fixed script ids; poll
                    bodies carry %MSGID%. *)
                 let poll_body outcome extra =
                   "[{\"id\":\"%MSGID%\",\"type\":\"user\"},"
                   ^ "{\"id\":\"msg_reply1\",\"type\":\"assistant\","
                   ^ "\"content\":[{\"type\":\"text\",\"text\":\"hi remote\"}]},"
                   ^ "{\"id\":\"msg_idle1\",\"type\":\"idle\",\"outcome\":\""
                   ^ outcome ^ "\"" ^ extra ^ "}]"
                 in
                 let drive sid =
                   add "POST" (base ^ "/api/session/" ^ sid ^ "/prompt")
                     200 "{}";
                   add "GET" (base ^ "/api/session/" ^ sid ^ "/permission")
                     200 "[]";
                   add "GET" (base ^ "/api/session/" ^ sid ^ "/form")
                     200 "[]";
                   add "GET"
                     (base ^ "/api/session/" ^ sid
                      ^ "/message?limit=200&order=asc")
                     200 (poll_body "succeeded" "")
                 in
                 let create sid =
                   add "POST" (base ^ "/api/session") 200
                     ("{\"data\":{\"id\":\"" ^ sid ^ "\"}}")
                 in
                 (* AE12-S46 poll multi-round helpers *)
                 let ses = base ^ "/api/session/ses_abc123" in
                 let prompt () = add "POST" (ses ^ "/prompt") 200 "{}" in
                 let perm_get code body =
                   add "GET" (ses ^ "/permission") code body
                 in
                 let form_get code body =
                   add "GET" (ses ^ "/form") code body
                 in
                 let msg_get code body =
                   add "GET" (ses ^ "/message?limit=200&order=asc")
                     code body
                 in
                 let perm1 =
                   "[{\"id\":\"perm1\",\"action\":\"bash\","
                   ^ "\"resources\":[\"ls\",\"pwd\"]}]"
                 in
                 let form1 =
                   "[{\"id\":\"form1\",\"metadata\":"
                   ^ "{\"kind\":\"question\"}}]"
                 in
                 let no_idle =
                   "[{\"id\":\"%MSGID%\",\"type\":\"user\"}]"
                 in
                 let reply id =
                   add "POST" (ses ^ "/permission/" ^ id ^ "/reply")
                     200 "{}"
                 in
                 let cancel id =
                   add "DELETE"
                     (ses ^ "/form/" ^ id ^ "?message="
                      ^ "This non-interactive run cannot ask the user "
                      ^ "questions, so the question was cancelled. "
                      ^ "Continue without an answer; make reasonable "
                      ^ "assumptions and state them.")
                     200 "{}"
                 in
                 (match mode with
                  | "runremote-create" ->
                      create "ses_remote1"; drive "ses_remote1"
                  | "runremote-create-switch" ->
                      create "ses_remote1";
                      add "POST" (base ^ "/api/session/ses_remote1/agent")
                        200 "{}";
                      add "POST" (base ^ "/api/session/ses_remote1/model")
                        200 "{}";
                      drive "ses_remote1"
                  | "runremote-existing" -> drive "ses_abc123"
                  | "runremote-continue" ->
                      add "GET" (base ^ "/api/session?limit=50&order=desc")
                        200 "[{\"id\":\"ses_cont1\"},{\"id\":\"ses_cont2\"}]";
                      drive "ses_cont1"
                  | "runremote-continue-empty" ->
                      add "GET" (base ^ "/api/session?limit=50&order=desc")
                        200 "[]";
                      create "ses_remote1"; drive "ses_remote1"
                  | "runremote-fork" ->
                      add "POST" (base ^ "/api/session/ses_abc123/fork")
                        200 "{\"data\":{\"id\":\"ses_forked1\"}}";
                      drive "ses_forked1"
                  | "runremote-fork-500" ->
                      add "POST" (base ^ "/api/session/ses_abc123/fork")
                        500 "{\"message\":\"boom fork\"}"
                  | "runremote-create-500" ->
                      add "POST" (base ^ "/api/session") 500
                        "{\"message\":\"boom create\"}"
                  | "runremote-create-noid" ->
                      add "POST" (base ^ "/api/session") 200 "{}"
                  | "runremote-prompt-500" ->
                      add "POST" (base ^ "/api/session/ses_abc123/prompt")
                        500 "{\"message\":\"boom prompt\"}"
                  | "runremote-switch-agent-500" ->
                      add "POST" (base ^ "/api/session/ses_abc123/agent")
                        500 "{\"message\":\"boom agent\"}"
                  | "runremote-switch-model-500" ->
                      add "POST" (base ^ "/api/session/ses_abc123/model")
                        500 "{\"data\":{\"message\":\"boom model\"}}"
                  | "runremote-idle-failed" ->
                      add "POST" (base ^ "/api/session/ses_abc123/prompt")
                        200 "{}";
                      add "GET"
                        (base ^ "/api/session/ses_abc123/permission")
                        200 "[]";
                      add "GET" (base ^ "/api/session/ses_abc123/form")
                        200 "[]";
                      add "GET"
                        (base
                         ^ "/api/session/ses_abc123/message?limit=200&order=asc")
                        200
                        (poll_body "failed"
                           ",\"error\":{\"message\":\"boom idle\"}")
                  | "runremote-idle-cancelled" ->
                      add "POST" (base ^ "/api/session/ses_abc123/prompt")
                        200 "{}";
                      add "GET"
                        (base ^ "/api/session/ses_abc123/permission")
                        200 "[]";
                      add "GET" (base ^ "/api/session/ses_abc123/form")
                        200 "[]";
                      add "GET"
                        (base
                         ^ "/api/session/ses_abc123/message?limit=200&order=asc")
                        200 (poll_body "cancelled" "")
                  | "runremote-permission" ->
                      add "POST" (base ^ "/api/session/ses_abc123/prompt")
                        200 "{}";
                      add "GET"
                        (base ^ "/api/session/ses_abc123/permission")
                        200
                        "[{\"id\":\"perm1\",\"action\":\"bash\",\"resources\":[\"ls\",\"pwd\"]}]";
                      add "POST"
                        (base
                         ^ "/api/session/ses_abc123/permission/perm1/reply")
                        200 "{}";
                      add "GET" (base ^ "/api/session/ses_abc123/form")
                        200 "[]";
                      add "GET"
                        (base
                         ^ "/api/session/ses_abc123/message?limit=200&order=asc")
                        200 (poll_body "succeeded" "")
                  | "runremote-form" ->
                      add "POST" (base ^ "/api/session/ses_abc123/prompt")
                        200 "{}";
                      add "GET"
                        (base ^ "/api/session/ses_abc123/permission")
                        200 "[]";
                      add "GET" (base ^ "/api/session/ses_abc123/form")
                        200
                        "[{\"id\":\"form1\",\"metadata\":{\"kind\":\"question\"}}]";
                      add "DELETE"
                        (base
                         ^ "/api/session/ses_abc123/form/form1?message="
                         ^ "This non-interactive run cannot ask the user "
                         ^ "questions, so the question was cancelled. "
                         ^ "Continue without an answer; make reasonable "
                         ^ "assumptions and state them.")
                        200 "{}";
                      add "GET"
                        (base
                         ^ "/api/session/ses_abc123/message?limit=200&order=asc")
                        200 (poll_body "succeeded" "")
                  | "runremote-poll-two-round" ->
                      prompt ();
                      perm_get 200 perm1; reply "perm1";
                      form_get 200 form1; cancel "form1";
                      msg_get 200 no_idle;
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-dedup" ->
                      prompt ();
                      perm_get 200 perm1; reply "perm1";
                      form_get 200 form1; cancel "form1";
                      msg_get 200 no_idle;
                      perm_get 200 perm1; form_get 200 form1;
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-msg500" ->
                      prompt ();
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 500 "{\"message\":\"boom message\"}";
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-msgnonarray" ->
                      prompt ();
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 "{\"data\":{\"x\":1}}";
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-perm500" ->
                      prompt ();
                      perm_get 500 "{\"message\":\"boom perm\"}";
                      form_get 200 "[]";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-form500" ->
                      prompt ();
                      perm_get 200 "[]";
                      form_get 500 "{\"message\":\"boom form\"}";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-multi-ask" ->
                      prompt ();
                      perm_get 200
                        ("[{\"id\":\"perm1\",\"action\":\"bash\","
                         ^ "\"resources\":[\"ls\",\"pwd\"]},"
                         ^ "{\"id\":\"perm2\",\"action\":\"read\","
                         ^ "\"resources\":[\"note.txt\"]}]");
                      reply "perm1"; reply "perm2";
                      form_get 200
                        ("[{\"id\":\"form1\",\"metadata\":"
                         ^ "{\"kind\":\"question\"}},"
                         ^ "{\"id\":\"form2\",\"metadata\":"
                         ^ "{\"kind\":\"elicitation\"}}]");
                      cancel "form1";
                      add "DELETE" (ses ^ "/form/form2") 200 "{}";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-three-failed" ->
                      prompt ();
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 no_idle;
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200 no_idle;
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200
                        (poll_body "failed"
                           ",\"error\":{\"message\":\"boom idle\"}")
                  | "runremote-poll-auto" ->
                      prompt ();
                      perm_get 200 perm1; reply "perm1";
                      form_get 200 "[]"; msg_get 200 no_idle;
                      perm_get 200
                        ("[{\"id\":\"perm2\",\"action\":\"read\","
                         ^ "\"resources\":[\"note.txt\"]}]");
                      reply "perm2";
                      form_get 200 "[]";
                      msg_get 200 (poll_body "succeeded" "")
                  | "runremote-poll-text-late" ->
                      prompt ();
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200
                        ("[{\"id\":\"%MSGID%\",\"type\":\"user\"},"
                         ^ "{\"id\":\"msg_early1\",\"type\":\"assistant\","
                         ^ "\"content\":[{\"type\":\"text\","
                         ^ "\"text\":\"early text\"}]}]");
                      perm_get 200 "[]"; form_get 200 "[]";
                      msg_get 200
                        ("[{\"id\":\"%MSGID%\",\"type\":\"user\"},"
                         ^ "{\"id\":\"msg_early1\",\"type\":\"assistant\","
                         ^ "\"content\":[{\"type\":\"text\","
                         ^ "\"text\":\"early text\"}]},"
                         ^ "{\"id\":\"msg_reply1\",\"type\":\"assistant\","
                         ^ "\"content\":[{\"type\":\"text\","
                         ^ "\"text\":\"hi remote\"}]},"
                         ^ "{\"id\":\"msg_idle1\",\"type\":\"idle\","
                         ^ "\"outcome\":\"succeeded\"}]")
                  | _ -> ())
             | _ -> drive_existing ())));
  Oracle_cases.detail_lines := [];
  let cwd = Filename.concat fix_root setup.Oracle_cases.cwd_sub in
  mkdir_p cwd;
  Unix.chdir cwd;
  (* result channel opened before dup2 *)
  let result_fd =
    Unix.openfile (Filename.concat io_root "result")
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o644
  in
  let stdin_fd = Unix.openfile (Filename.concat io_root "stdin") [ Unix.O_RDONLY ] 0 in
  let stdout_fd =
    Unix.openfile (Filename.concat io_root "stdout")
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o644
  in
  let stderr_fd =
    Unix.openfile (Filename.concat io_root "stderr")
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o644
  in
  Unix.dup2 stdin_fd Unix.stdin;
  Unix.dup2 stdout_fd Unix.stdout;
  Unix.dup2 stderr_fd Unix.stderr;
  let code =
    try body ()
    with
    | Cli.Cli_exit n -> n
    | exn ->
        Oracle_cases.d ("exn " ^ Printexc.to_string exn);
        -1
  in
  flush stdout;
  flush stderr;
  let out = read_file (Filename.concat io_root "stdout") in
  let err = read_file (Filename.concat io_root "stderr") in
  let clog = Cliscript.drain_log () in
  let buf = Buffer.create 4096 in
  Buffer.add_string buf ("== " ^ id ^ "\n");
  Buffer.add_string buf (Printf.sprintf "code %d\n" code);
  List.iter (fun l -> Buffer.add_string buf (l ^ "\n")) !Oracle_cases.detail_lines;
  let out =
    if List.assoc_opt "OPENCODE_CLI_TTY" setup.Oracle_cases.env = Some "1"
    then tty_normalize (normalize out)
    else normalize out
  in
  Buffer.add_string buf ("stdout " ^ esc out ^ "\n");
  Buffer.add_string buf ("stderr " ^ esc (normalize err) ^ "\n");
  Buffer.add_string buf ("clog " ^ esc (normalize (String.concat "\n" clog)) ^ "\n");
  Buffer.add_string buf "fs-begin\n";
  List.iter (fun l -> Buffer.add_string buf (l ^ "\n")) (fs_dump ());
  Buffer.add_string buf "fs-end\n";
  Buffer.add_string buf (".. " ^ id ^ "\n");
  let text = Buffer.contents buf in
  ignore (Unix.write result_fd (Bytes.of_string text) 0 (String.length text));
  Unix.close result_fd;
  0

let setup_case id =
  let setup = List.assoc id Oracle_cases.setups in
  rm_rf fix_root;
  rm_rf io_root;
  mkdir_p fix_root;
  mkdir_p io_root;
  List.iter (fun d -> mkdir_p (Filename.concat fix_root d)) setup.Oracle_cases.dirs;
  List.iter
    (fun (path, content) ->
      let abs = Filename.concat fix_root path in
      mkdir_p (Filename.dirname abs);
      write_file abs content;
      if String.length path >= 6 && String.sub path 0 6 = "tools/" then
        Unix.chmod abs 0o755)
    setup.Oracle_cases.files;
  List.iter
    (fun (path, target) ->
      let abs = Filename.concat fix_root path in
      mkdir_p (Filename.dirname abs);
      Unix.symlink target abs)
    setup.Oracle_cases.links;
  (* AE12-S44: fifo/chmod seeding via case env keys (no setup
     record change); SLA harness seeds virtual kind=3 for fifos
     and models no perm bits for chmods (uid0 bypass). *)
  (match List.assoc_opt "OPENCODE_CLI_FIFOS" setup.Oracle_cases.env with
   | None -> ()
   | Some spec ->
       List.iter
         (fun path ->
           let abs = Filename.concat fix_root path in
           mkdir_p (Filename.dirname abs);
           Unix.mkfifo abs 0o644)
         (String.split_on_char ',' spec));
  (match List.assoc_opt "OPENCODE_CLI_CHMODS" setup.Oracle_cases.env with
   | None -> ()
   | Some spec ->
       List.iter
         (fun item ->
           match String.split_on_char ':' item with
           | [ path; mode ] ->
               Unix.chmod (Filename.concat fix_root path)
                 (int_of_string mode)
           | _ -> ())
         (String.split_on_char ',' spec));
  (* AE12-S45: sparse seeding via case env key; SLA harness
     seeds virtual kind=4 with the same size. *)
  (match List.assoc_opt "OPENCODE_CLI_SPARSE" setup.Oracle_cases.env with
   | None -> ()
   | Some spec ->
       List.iter
         (fun item ->
           match String.split_on_char ':' item with
           | [ path; size ] ->
               let abs = Filename.concat fix_root path in
               mkdir_p (Filename.dirname abs);
               let fd =
                 Unix.openfile abs [ Unix.O_CREAT; Unix.O_WRONLY ] 0o644
               in
               Unix.ftruncate fd (int_of_string size);
               Unix.close fd
           | _ -> ())
         (String.split_on_char ',' spec));
  (* AE12-S47: unix-socket seeding via case env key; SLA
     harness seeds virtual kind=3 (special, never read). *)
  (match List.assoc_opt "OPENCODE_CLI_SOCKS" setup.Oracle_cases.env with
   | None -> ()
   | Some spec ->
       List.iter
         (fun path ->
           let abs = Filename.concat fix_root path in
           mkdir_p (Filename.dirname abs);
           let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
           Unix.bind fd (Unix.ADDR_UNIX abs);
           Unix.close fd)
         (String.split_on_char ',' spec));
  write_file (Filename.concat io_root "stdin") setup.Oracle_cases.stdin;
  write_file (Filename.concat io_root "result") "";
  let base_env =
    [ (* AE12-S20: pin TZ so stats localtime faces are
         deterministic; SLA side injects SdTz base offset 0 *)
      ("TZ", "UTC0");
      ("PATH", "/usr/bin:/bin");
      ("HOME", Filename.concat fix_root "home");
      ("TMPDIR", Filename.concat fix_root "tmp") ]
  in
  let env =
    List.fold_left
      (fun acc (k, v) -> (k, v) :: List.remove_assoc k acc)
      base_env setup.Oracle_cases.env
  in
  (* runtime library path pass-through so the bytecode child
     can load dllunix when ocamlrun comes from a non-system
     toolchain; not part of the case env surface *)
  let env =
    List.fold_left
      (fun acc k ->
        match Sys.getenv_opt k with
        | Some v -> (k, v) :: acc
        | None -> acc)
      env [ "CAML_LD_LIBRARY_PATH"; "OCAMLLIB" ]
  in
  let env =
    ("CLI_CASE", id) :: ("CLI_RESULT", Filename.concat io_root "result")
    :: ("CLI_FIX", fix_root) :: env
  in
  Array.of_list (List.map (fun (k, v) -> k ^ "=" ^ v) env)

let parent () =
  List.iter
    (fun (id, _) ->
      let env = setup_case id in
      (match Unix.fork () with
       | 0 ->
           (try
              Unix.execve Sys.executable_name
                [| Sys.executable_name; "--case"; id |] env
            with _ -> ());
           exit 127
       | pid ->
           let _, status = Unix.waitpid [] pid in
           let result = read_file (Filename.concat io_root "result") in
           if result = "" then begin
             let st =
               match status with
               | Unix.WEXITED n -> "exit " ^ string_of_int n
               | Unix.WSIGNALED n -> "signal " ^ string_of_int n
               | Unix.WSTOPPED n -> "stopped " ^ string_of_int n
             in
             Printf.printf "== %s\ncode -99\ndetail CRASH %s\n.. %s\n" id st id
           end
           else print_string result);
      flush stdout)
    Oracle_cases.bodies;
  0

let () =
  let argv = Sys.argv in
  if Array.length argv >= 3 && argv.(1) = "--case" then exit (run_case argv.(2))
  else exit (parent ())
