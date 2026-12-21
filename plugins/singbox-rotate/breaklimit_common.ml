(* breaklimit shared state: the tui part writes commands
   (/breaklimit-start, /breaklimit-stop, /breaklimit-next,
   /breaklimit-status, /breaklimit-probe) into the shared state
   file; the server part reads it on every session/retry hook.
   Both parts also use the sing-box discovery/install and Clash
   API helpers here.

   State file shape:
     {"enabled":bool,"current":string,"current_ms":int,
      "nodes":[{"tag":string,"ms":int}...],"exhausted":[string...],
      "api_port":int,"port":int,"updated":int (epoch ms)} *)

let home_dir () = Option.value (Sys.getenv_opt "HOME") ~default:"."

let state_dir () =
  let base =
    match Sys.getenv_opt "XDG_STATE_HOME" with
    | Some d when String.trim d <> "" -> String.trim d
    | _ -> Filename.concat (Filename.concat (home_dir ()) ".local") "state"
  in
  Filename.concat (Filename.concat base "opencode") "singbox-rotate"

let state_path () = Filename.concat (state_dir ()) "breaklimit.json"

let exe_dir () =
  try Filename.dirname (Unix.realpath Sys.executable_name)
  with _ -> Filename.dirname Sys.executable_name

let read_file path =
  try
    let ic = open_in path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> Some (In_channel.input_all ic))
  with _ -> None

type node = {
  tag : string;
  name : string;
  host : string; (* server address / IP, never credentials *)
  kind : string; (* vless, vmess, trojan, shadowsocks, hysteria2, http, socks *)
  port : int;
  transport : string; (* tcp, ws, grpc, http, ... *)
  group : string; (* subscription group, e.g. 订阅分组1 *)
  region : string; (* country/region code from the node name flag, e.g. HK *)
  ms : int; (* latency *)
  speed : int; (* bytes per second, 0 = not measured *)
  alive : bool; (* last probe answered; dead nodes stay listed *)
}

let empty_node ~tag =
  { tag; name = tag; host = ""; kind = ""; port = 0; transport = ""; group = ""; region = ""; ms = 0; speed = 0; alive = true }

let pretty_speed bps =
  if bps <= 0 then "-"
  else if bps >= 1_000_000 then Printf.sprintf "%.1fMB/s" (float_of_int bps /. 1e6)
  else Printf.sprintf "%dKB/s" (bps / 1024)

let endpoint (n : node) =
  if n.host = "" then Printf.sprintf ":%d" n.port
  else Printf.sprintf "%s:%d" n.host n.port

let node_line ~current i (n : node) =
  let mark =
    if n.tag = current then "▶" else if not n.alive then "✕" else " "
  in
  let kind =
    if n.kind = "" then ""
    else if n.transport = "" || n.transport = "tcp" then n.kind
    else n.kind ^ "/" ^ n.transport
  in
  Printf.sprintf "  #%d %s %s [%s] %s %s %s %s" (i + 1) mark
    (if n.name = "" then n.tag else n.name)
    (if n.group = "" then "-" else n.group)
    kind (endpoint n)
    (if n.alive then Printf.sprintf "%dms" n.ms else "不可用")
    (pretty_speed n.speed)


type state = {
  enabled : bool;
  current : string;
  current_ms : int;
  nodes : node list;
  exhausted : string list;
  api_port : int;
  port : int;
  (* 1-based position of the current node in the speed-ordered table:
     the TUI composer marker shows br-<index>. 0 = none. *)
  index : int;
  (* Nodes that failed recently (free-limit or dead), tag -> epoch
     seconds of the failure. Persisted so a restart does not retry
     them first; entries older than [cooldown_s] are ignored. *)
  cooldown : (string * int) list;
  (* Seconds a cooldown entry stays effective. *)
  cooldown_s : int;
  (* Session that owns [exhausted]: a new conversation starts with a
     clean chain, so a node spent in the previous one is not skipped
     while it may be perfectly usable. *)
  chain_session : string;
}

let default_state =
  {
    enabled = true;
    current = "";
    current_ms = 0;
    nodes = [];
    exhausted = [];
    api_port = 9090;
    port = 10808;
    index = 0;
    cooldown = [];
    cooldown_s = 600;
    chain_session = "";
  }

let read_state () =
  match read_file (state_path ()) with
  | None -> default_state
  | Some text -> (
      match Json.parse text with
      | Error _ -> default_state
      | Ok json ->
          let str name =
            match Json.find name json with
            | Some (Json.String s) -> s
            | _ -> ""
          in
          let num name default =
            match Json.find name json with
            | Some (Json.Number n) ->
                Option.value (int_of_string_opt n) ~default
            | _ -> default
          in
          let nodes =
            match Json.find "nodes" json with
            | Some (Json.Array items) ->
                List.filter_map
                  (function
                    | Json.Object fields ->
                        let s name =
                          match List.assoc_opt name fields with
                          | Some (Json.String v) -> v
                          | _ -> ""
                        in
                        let n name =
                          match List.assoc_opt name fields with
                          | Some (Json.Number v) ->
                              Option.value (int_of_string_opt v) ~default:0
                          | _ -> 0
                        in
                        let tag = s "tag" in
                        if tag = "" then None
                        else
                          Some
                            {
                              tag;
                              name = (let v = s "name" in if v = "" then tag else v);
                              host = s "host";
                              kind = s "kind";
                              port = n "port";
                              transport = s "transport";
                              group = s "group";
                              region = s "region";
                              ms = n "ms";
                              speed = n "speed";
                              alive =
                                (match List.assoc_opt "alive" fields with
                                 | Some (Json.Bool b) -> b
                                 | _ -> true);
                            }
                    | _ -> None)
                  items
            | _ -> []
          in
          let exhausted =
            match Json.find "exhausted" json with
            | Some (Json.Array items) ->
                List.filter_map
                  (function Json.String s -> Some s | _ -> None)
                  items
            | _ -> []
          in
          {
            enabled =
              (match Json.find "enabled" json with
               | Some (Json.Bool b) -> b
               | _ -> default_state.enabled);
            current = str "current";
            current_ms = num "current_ms" 0;
            nodes;
            exhausted;
            api_port = num "api_port" default_state.api_port;
            port = num "port" default_state.port;
            index = num "index" 0;
            cooldown =
              (match Json.find "cooldown" json with
               | Some (Json.Array items) ->
                   List.filter_map
                     (function
                       | Json.Object fields -> (
                           match
                             ( List.assoc_opt "tag" fields,
                               List.assoc_opt "until" fields )
                           with
                           | Some (Json.String tag), Some (Json.Number n) ->
                               Option.map
                                 (fun until -> (tag, until))
                                 (int_of_string_opt n)
                           | _ -> None)
                       | _ -> None)
                     items
               | _ -> []);
            cooldown_s = num "cooldown_s" 600;
            chain_session = str "chain_session";
          })

let write_state (state : state) =
  let path = state_path () in
  let rec mkdir_p dir =
    if dir = "" || dir = "." || Sys.file_exists dir then ()
    else begin
      mkdir_p (Filename.dirname dir);
      try Unix.mkdir dir 0o700 with _ -> ()
    end
  in
  mkdir_p (Filename.dirname path);
  let nodes_json =
    Json.Array
      (List.map
         (fun (n : node) ->
           Json.Object
             [
               ("tag", Json.String n.tag);
               ("name", Json.String n.name);
               ("host", Json.String n.host);
               ("kind", Json.String n.kind);
               ("port", Json.Number (string_of_int n.port));
               ("transport", Json.String n.transport);
               ("group", Json.String n.group);
               ("region", Json.String n.region);
               ("ms", Json.Number (string_of_int n.ms));
               ("speed", Json.Number (string_of_int n.speed));
               ("alive", Json.Bool n.alive);
             ])
         state.nodes)
  in
  let now_ms =
    Int64.to_int (Int64.of_float (Unix.gettimeofday () *. 1000.))
  in
  try
    let fd =
      Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
    in
    let text =
      Json.to_string
        (Json.Object
           [
             ("enabled", Json.Bool state.enabled);
             ("current", Json.String state.current);
             ("current_ms", Json.Number (string_of_int state.current_ms));
             ("nodes", nodes_json);
             ( "exhausted",
               Json.Array
                 (List.map (fun s -> Json.String s) state.exhausted) );
             ("api_port", Json.Number (string_of_int state.api_port));
             ("port", Json.Number (string_of_int state.port));
             ("index", Json.Number (string_of_int state.index));
             ( "cooldown",
               Json.Array
                 (List.map
                    (fun (tag, until) ->
                      Json.Object
                        [
                          ("tag", Json.String tag);
                          ("until", Json.Number (string_of_int until));
                        ])
                    state.cooldown) );
             ("cooldown_s", Json.Number (string_of_int state.cooldown_s));
             ("chain_session", Json.String state.chain_session);
             ("updated", Json.Number (string_of_int now_ms));
           ])
      ^ "\n"
    in
    let rec write_all off =
      if off < String.length text then begin
        let n = Unix.write_substring fd text off (String.length text - off) in
        write_all (off + n)
      end
    in
    write_all 0;
    Unix.close fd
  with _ -> ()

(* A node is cooling down when a persisted failure entry is still
   inside the window; expired entries are ignored (and pruned on the
   next write). *)
let cooling (state : state) tag =
  let now = int_of_float (Unix.gettimeofday ()) in
  match List.assoc_opt tag state.cooldown with
  | Some until -> until > now
  | None -> false

let mark_cooling (state : state) tag =
  let now = int_of_float (Unix.gettimeofday ()) in
  let until = now + state.cooldown_s in
  {
    state with
    cooldown =
      (tag, until) :: List.remove_assoc tag state.cooldown;
  }

let prune_cooldown (state : state) =
  let now = int_of_float (Unix.gettimeofday ()) in
  {
    state with
    cooldown = List.filter (fun (_, until) -> until > now) state.cooldown;
  }

let status_text (state : state) =
  if not state.enabled then
    "breaklimit: off · /breaklimit-start 开启"
  else
    let header =
      Printf.sprintf "breaklimit: on · 当前 %s (%dms) · 节点 %d · 本轮已用尽 %d"
        (if state.current = "" then "无" else state.current)
        state.current_ms (List.length state.nodes)
        (List.length state.exhausted)
    in
    let node_lines =
      List.mapi
        (fun i (n : node) ->
          node_line ~current:state.current i n
          ^ if List.mem n.tag state.exhausted then " ✕本轮已用尽" else "")
        state.nodes
    in
    String.concat "\n" (header :: node_lines)

(* ---------- process / Clash API helpers ---------- *)

let run_cmd_capture argv =
  let r, w = Unix.pipe ~cloexec:true () in
  let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
  let pid =
    try Unix.create_process argv.(0) argv devnull w w
    with _ ->
      Unix.close r;
      Unix.close w;
      Unix.close devnull;
      -1
  in
  Unix.close devnull;
  if pid < 0 then (127, "")
  else begin
    Unix.close w;
    let buf = Buffer.create 4096 in
    let tmp = Bytes.create 4096 in
    let rec read_loop () =
      match Unix.read r tmp 0 (Bytes.length tmp) with
      | 0 -> ()
      | n ->
          Buffer.add_subbytes buf tmp 0 n;
          read_loop ()
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> read_loop ()
      | exception _ -> ()
    in
    read_loop ();
    Unix.close r;
    let code =
      match snd (Unix.waitpid [] pid) with
      | Unix.WEXITED c -> c
      | _ -> 1
    in
    (code, Buffer.contents buf)
  end

let find_sing_box () =
  let candidates =
    (match Sys.getenv_opt "SINGBOX_BIN" with
     | Some p when p <> "" -> [ p ]
     | _ -> [])
    @ [ Filename.concat (exe_dir ()) "sing-box" ]
    @ (match Sys.getenv_opt "PATH" with
       | Some path ->
           String.split_on_char ':' path
           |> List.map (fun d ->
                  if d = "" then "sing-box" else Filename.concat d "sing-box")
       | None -> [])
    @ [
        "/usr/local/bin/sing-box";
        "/usr/bin/sing-box";
        Filename.concat (Filename.concat (state_dir ()) "bin") "sing-box";
      ]
  in
  List.find_opt
    (fun path ->
      try
        Unix.access path [ Unix.X_OK ];
        true
      with Unix.Unix_error _ -> false)
    candidates

let detect_arch () =
  let code, out = run_cmd_capture [| "uname"; "-m" |] in
  if code <> 0 then None
  else
    match String.trim out with
    | "x86_64" | "amd64" -> Some "amd64"
    | "aarch64" | "arm64" -> Some "arm64"
    | _ -> None

(* Download the sing-box release tarball into the state bin dir.
   Returns the installed binary path. *)
let install_sing_box ?mirror () =
  match detect_arch () with
  | None -> None
  | Some arch ->
      let url =
        match mirror with
        | Some u when u <> "" -> u
        | _ ->
            Printf.sprintf
              "https://github.com/SagerNet/sing-box/releases/download/v1.10.7/sing-box-1.10.7-linux-%s.tar.gz"
              arch
      in
      let bin_dir = Filename.concat (state_dir ()) "bin" in
      let target = Filename.concat bin_dir "sing-box" in
      let tmp = Filename.temp_file "singbox-" ".tar.gz" in
      let dl_code, _ =
        run_cmd_capture
          [| "curl"; "-fsSL"; "--max-time"; "60"; "-o"; tmp; url |]
      in
      if dl_code <> 0 then begin
        (try Sys.remove tmp with _ -> ());
        None
      end
      else begin
        (try Unix.mkdir (state_dir ()) 0o700 with _ -> ());
        (try Unix.mkdir bin_dir 0o700 with _ -> ());
        let ex_code, _ =
          run_cmd_capture
            [|
              "tar";
              "-xzf";
              tmp;
              "-C";
              bin_dir;
              "--strip-components=1";
              "--wildcards";
              "*/sing-box";
            |]
        in
        (try Sys.remove tmp with _ -> ());
        if ex_code = 0 && Sys.file_exists target then begin
          (try Unix.chmod target 0o755 with _ -> ());
          Some target
        end
        else None
      end

(* GET /proxies/<tag>/delay: one delay test; dead node = None. *)
let clash_delay_once ~api_port ~timeout_ms tag =
  let url =
    Printf.sprintf
      "http://127.0.0.1:%d/proxies/%s/delay?url=https://www.gstatic.com/generate_204&timeout=%d"
      api_port tag timeout_ms
  in
  let code, body =
    run_cmd_capture
      [|
        "curl";
        "-sS";
        "--max-time";
        Printf.sprintf "%.1f" (float_of_int timeout_ms /. 1000. +. 2.);
        url;
      |]
  in
  if code <> 0 then None
  else
    match Json.parse body with
    | Ok obj -> (
        match Json.find "delay" obj with
        | Some (Json.Number n) -> int_of_string_opt n
        | _ -> None)
    | Error _ -> None

(* PUT /proxies/pool {"name": tag}: switch the selector. *)
let clash_put_pool ~api_port tag =
  let url = Printf.sprintf "http://127.0.0.1:%d/proxies/pool" api_port in
  let body = Json.to_string (Json.Object [ ("name", Json.String tag) ]) in
  let code, _ =
    run_cmd_capture
      [|
        "curl";
        "-fsS";
        "--max-time";
        "5";
        "-X";
        "PUT";
        "-H";
        "Content-Type: application/json";
        "-d";
        body;
        url;
      |]
  in
  code = 0

(* Throughput sample for one node, through the mixed inbound while
   [tag] is selected: download a bounded URL with curl and divide
   bytes by elapsed time. Returns bytes/second (0 on failure). *)
let measure_speed ~port ~url ~timeout_s tag api_port =
  if not (clash_put_pool ~api_port tag) then 0
  else
    let proxy = Printf.sprintf "http://127.0.0.1:%d" port in
    let started = Unix.gettimeofday () in
    let code, body =
      run_cmd_capture
        [|
          "curl";
          "-sS";
          "--max-time";
          Printf.sprintf "%.1f" timeout_s;
          "--proxy";
          proxy;
          url;
        |]
    in
    let elapsed = Unix.gettimeofday () -. started in
    if code <> 0 || elapsed <= 0. then 0
    else int_of_float (float_of_int (String.length body) /. elapsed)

(* ---------- sing-box lifecycle (shared by tui and server) ---------- *)

(* Kill every sing-box process this user runs. The plugin owns its
   instance, and /breaklimit-kill is the explicit user request, so a
   full sweep by name is intended here. Returns how many we signalled. *)
let kill_sing_box () =
  let code, out = run_cmd_capture [| "pgrep"; "-x"; "sing-box" |] in
  if code <> 0 then 0
  else
    let pids =
      String.split_on_char '\n' (String.trim out)
      |> List.filter_map int_of_string_opt
    in
    List.iter
      (fun pid -> try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ())
      pids;
    (* Give the kernel a moment to reap the listeners. *)
    let deadline = Unix.gettimeofday () +. 3. in
    let still () =
      List.exists
        (fun pid ->
          try Unix.kill pid 0; true with Unix.Unix_error _ -> false)
        pids
    in
    while still () && Unix.gettimeofday () < deadline do
      Unix.sleepf 0.05
    done;
    List.length pids

let start_sing_box_process bin config_path port api_port =
  let listening p =
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Fun.protect
      ~finally:(fun () -> try Unix.close sock with _ -> ())
      (fun () ->
        Unix.set_nonblock sock;
        try
          Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, p));
          true
        with
        | Unix.Unix_error (Unix.EINPROGRESS, _, _) -> (
            match Unix.select [] [ sock ] [] 0.3 with
            | _, _ :: _, _ -> Unix.getsockopt_error sock = None
            | _ -> false)
        | Unix.Unix_error _ -> false)
  in
  if listening port && listening api_port then true
  else
    let log_path = Filename.concat (state_dir ()) "sing-box.log" in
    try
      let log_fd =
        Unix.openfile log_path
          [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ]
          0o600
      in
      let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
      let pid =
        Unix.create_process bin [| bin; "run"; "-c"; config_path |] devnull
          log_fd log_fd
      in
      Unix.close log_fd;
      Unix.close devnull;
      let rec wait tries =
        if listening port then true
        else if tries <= 0 then false
        else
          match Unix.waitpid [ Unix.WNOHANG ] pid with
          | 0, _ ->
              Unix.sleepf 0.1;
              wait (tries - 1)
          | _, _ -> false
      in
      wait 50
    with _ -> false
