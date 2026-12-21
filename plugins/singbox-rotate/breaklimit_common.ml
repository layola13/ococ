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

let mkdir_p dir =
  let rec go d =
    if d = "" || d = "." || d = "/" || Sys.file_exists d then ()
    else begin
      go (Filename.dirname d);
      try Unix.mkdir d 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let state_dir () =
  let base =
    match Sys.getenv_opt "XDG_STATE_HOME" with
    | Some d when String.trim d <> "" -> String.trim d
    | _ -> Filename.concat (Filename.concat (home_dir ()) ".local") "state"
  in
  Filename.concat (Filename.concat base "opencode") "singbox-rotate"

let state_path () = Filename.concat (state_dir ()) "breaklimit.json"

(* Pure-OCaml SHA-256 (no external digest dependency): returns the
   lowercase hex digest of a file's bytes. *)
let sha256_hex_of_string data =
  let k =
    [|
      1116352408l; 1899447441l; -1245643825l; -373957723l; 961987163l;
      1508970993l; -1841331548l; -1424204075l; -670586216l; 310598401l;
      607225278l; 1426881987l; 1925078388l; -2132889090l; -1680079193l;
      -1046744716l; -459576895l; -272742522l; 264347078l; 604807628l;
      770255983l; 1249150122l; 1555081692l; 1996064986l; -1740746414l;
      -1473132947l; -1341970488l; -1084653625l; -958395405l; -710438585l;
      113926993l; 338241895l; 666307205l; 773529912l; 1294757372l;
      1396182291l; 1695183700l; 1986661051l; -2117940946l; -1838011259l;
      -1564481375l; -1474664885l; -1035236496l; -949202525l; -778901479l;
      -694614492l; -200395387l; 275423344l; 430227734l; 506948616l;
      659060556l; 883997877l; 958139571l; 1322822218l; 1537002063l;
      1747873779l; 1955562222l; 2024104815l; -2067236844l; -1933114872l;
      -1866530822l; -1538233109l; -1090935817l; -965641998l;
    |]
  in
  let rotr x n = Int32.logor (Int32.shift_right_logical x n) (Int32.shift_left x (32 - n)) in
  let h =
    [|
      0x6a09e667l; 0xbb67ae85l; 0x3c6ef372l; 0xa54ff53al; 0x510e527fl;
      0x9b05688cl; 0x1f83d9abl; 0x5be0cd19l;
    |]
  in
  let len = String.length data in
  let bitlen = Int64.mul (Int64.of_int len) 8L in
  let padded_len = ((len + 9 + 63) / 64) * 64 in
  let msg = Bytes.make padded_len '\000' in
  Bytes.blit_string data 0 msg 0 len;
  Bytes.set msg len '\128';
  for i = 0 to 7 do
    Bytes.set
      msg
      (padded_len - 1 - i)
      (Char.chr (Int64.to_int (Int64.logand (Int64.shift_right bitlen (i * 8)) 0xffL)))
  done;
  let w = Array.make 64 0l in
  for block = 0 to (padded_len / 64) - 1 do
    let base = block * 64 in
    for t = 0 to 15 do
      let i = base + (t * 4) in
      w.(t) <-
        Int32.logor
          (Int32.shift_left (Int32.of_int (Char.code (Bytes.get msg i))) 24)
          (Int32.logor
             (Int32.shift_left (Int32.of_int (Char.code (Bytes.get msg (i + 1)))) 16)
             (Int32.logor
                (Int32.shift_left (Int32.of_int (Char.code (Bytes.get msg (i + 2)))) 8)
                (Int32.of_int (Char.code (Bytes.get msg (i + 3))))))
    done;
    for t = 16 to 63 do
      let s0 =
        Int32.logxor (rotr w.(t - 15) 7)
          (Int32.logxor (rotr w.(t - 15) 18) (Int32.shift_right_logical w.(t - 15) 3))
      in
      let s1 =
        Int32.logxor (rotr w.(t - 2) 17)
          (Int32.logxor (rotr w.(t - 2) 19) (Int32.shift_right_logical w.(t - 2) 10))
      in
      w.(t) <- Int32.add (Int32.add w.(t - 16) s0) (Int32.add w.(t - 7) s1)
    done;
    let (a, b, c, d, e, f, g, hh) =
      ( h.(0), h.(1), h.(2), h.(3), h.(4), h.(5), h.(6), h.(7) )
    in
    let vars = ref (a, b, c, d, e, f, g, hh) in
    for t = 0 to 63 do
      let (a, b, c, d, e, f, g, hh) = !vars in
      let s1 =
        Int32.logxor (rotr e 6) (Int32.logxor (rotr e 11) (rotr e 25))
      in
      let ch = Int32.logxor (Int32.logand e f) (Int32.logand (Int32.lognot e) g) in
      let t1 =
        Int32.add hh
          (Int32.add s1 (Int32.add ch (Int32.add k.(t) w.(t))))
      in
      let s0 =
        Int32.logxor (rotr a 2) (Int32.logxor (rotr a 13) (rotr a 22))
      in
      let maj =
        Int32.logor (Int32.logand a b)
          (Int32.logor (Int32.logand a c) (Int32.logand b c))
      in
      let t2 = Int32.add s0 maj in
      vars := (Int32.add t1 t2, a, b, c, Int32.add d t1, e, f, g)
    done;
    let (a, b, c, d, e, f, g, hh) = !vars in
    h.(0) <- Int32.add h.(0) a;
    h.(1) <- Int32.add h.(1) b;
    h.(2) <- Int32.add h.(2) c;
    h.(3) <- Int32.add h.(3) d;
    h.(4) <- Int32.add h.(4) e;
    h.(5) <- Int32.add h.(5) f;
    h.(6) <- Int32.add h.(6) g;
    h.(7) <- Int32.add h.(7) hh
  done;
  let buf = Buffer.create 64 in
  Array.iter
    (fun x ->
      for i = 3 downto 0 do
        let byte =
          Int32.to_int
            (Int32.logand (Int32.shift_right_logical x (i * 8)) 0xffl)
        in
        Buffer.add_string buf (Printf.sprintf "%02x" byte)
      done)
    h;
  Buffer.contents buf

let sha256_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> sha256_hex_of_string (In_channel.input_all ic))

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
  eligible : bool;
      (* policy allows switching to this node (region policy);
         separate from [alive] so a probe can never resurrect an
         excluded node *)
}

let empty_node ~tag =
  {
    tag; name = tag; host = ""; kind = ""; port = 0; transport = "";
    group = ""; region = ""; ms = 0; speed = 0; alive = true;
    eligible = true;
  }

let pretty_speed bps =
  if bps <= 0 then "-"
  else if bps >= 1_000_000 then Printf.sprintf "%.1fMB/s" (float_of_int bps /. 1e6)
  else Printf.sprintf "%dKB/s" (bps / 1024)

let endpoint (n : node) =
  if n.host = "" then Printf.sprintf ":%d" n.port
  else Printf.sprintf "%s:%d" n.host n.port

let node_line ~current i (n : node) =
  let mark =
    if n.tag = current then "▶"
    else if not n.eligible then "⊘"
    else if not n.alive then "✕"
    else " "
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
    (if not n.eligible then "已排除"
     else if n.alive then Printf.sprintf "%dms" n.ms
     else "不可用")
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
  (* Epoch seconds of the last automatic rotation, persisted because
     every hook invocation is a fresh process: the in-memory
     last_rotate never survives, so the cooldown gate must read
     this field. *)
  last_rotate_s : int;
  (* Probe/speedtest parameters published by the server part from
     its .env, so the tui part reuses the same values instead of
     hardcoding its own. *)
  speed_tries : int;
  speed_timeout_s : int;
  speedtest_top : int;
  speedtest_url : string;
  speedtest_timeout_s : int;
  (* SHA-256 hex of the generated sing-box config the running
     instance was started with; "" = none. A changed hash forces a
     restart of our own instance instead of reusing stale outbounds. *)
  config_hash : string;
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
    last_rotate_s = 0;
    speed_tries = 3;
    speed_timeout_s = 5;
    speedtest_top = 5;
    speedtest_url = "https://speed.cloudflare.com/__down?bytes=1000000";
    speedtest_timeout_s = 3;
    config_hash = "";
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
                              (* Old state files have no eligible
                                 field: default from alive. *)
                              eligible =
                                (match List.assoc_opt "eligible" fields with
                                 | Some (Json.Bool b) -> b
                                 | _ ->
                                     (match List.assoc_opt "alive" fields with
                                      | Some (Json.Bool b) -> b
                                      | _ -> true));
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
            last_rotate_s = num "last_rotate_s" 0;
            speed_tries = num "speed_tries" 3;
            speed_timeout_s = num "speed_timeout_s" 5;
            speedtest_top = num "speedtest_top" 5;
            speedtest_url =
              (let v = str "speedtest_url" in
               if v = "" then default_state.speedtest_url else v);
            speedtest_timeout_s = num "speedtest_timeout_s" 3;
            config_hash = str "config_hash";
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
               ("eligible", Json.Bool n.eligible);
             ])
         state.nodes)
  in
  let now_ms =
    Int64.to_int (Int64.of_float (Unix.gettimeofday () *. 1000.))
  in
  try
    let fd =
      Unix.openfile
        (path ^ ".tmp." ^ string_of_int (Unix.getpid ()))
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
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
             ("last_rotate_s", Json.Number (string_of_int state.last_rotate_s));
             ("speed_tries", Json.Number (string_of_int state.speed_tries));
             ("speed_timeout_s", Json.Number (string_of_int state.speed_timeout_s));
             ("speedtest_top", Json.Number (string_of_int state.speedtest_top));
             ("speedtest_url", Json.String state.speedtest_url);
             ( "speedtest_timeout_s",
               Json.Number (string_of_int state.speedtest_timeout_s) );
             ("config_hash", Json.String state.config_hash);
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
    (try Unix.fsync fd with _ -> ());
    Unix.close fd;
    Unix.rename
      (path ^ ".tmp." ^ string_of_int (Unix.getpid ()))
      path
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
      let checksum_ok =
        match mirror with
        | Some _ -> true (* custom mirror URL: no pinned sum *)
        | None ->
            let expected =
              match arch with
              | "amd64" ->
                  "1951a0785c8b4e1e21e0640227a49528ca772aec3d680061652e3d6b687e00fe"
              | "arm64" ->
                  "15b43a0a50b4e6962aca819d4f3055aaac75ca7481350d4aaebe93ed06b7af49"
              | _ -> ""
            in
            expected <> "" && (try sha256_file tmp = expected with _ -> false)
      in
      if dl_code <> 0 || not checksum_ok then begin
        (try Sys.remove tmp with _ -> ());
        None
      end
      else begin
        mkdir_p (state_dir ());
        mkdir_p bin_dir;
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
        let version_ok =
          ex_code = 0 && Sys.file_exists target
          && fst (run_cmd_capture [| target; "version" |]) = 0
        in
        if version_ok then begin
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

(* Concurrent map over [items] with at most [workers] tasks running.
   Used by the startup probe: each delay test is an independent curl
   to the Clash API, so hundreds of nodes from a big subscription can
   be measured in parallel instead of one by one. Results keep the
   input order. A task exception is a failure (None). *)
let pmap ~workers (f : 'a -> 'b option) (items : 'a list) : 'b list =
  let workers = max 1 workers in
  let results = Array.make (List.length items) None in
  let next = ref 0 in
  let mutex = Mutex.create () in
  let take () =
    Mutex.lock mutex;
    let i = if !next < Array.length results then Some !next else None in
    (match i with Some i -> next := i + 1 | None -> ());
    Mutex.unlock mutex;
    i
  in
  let worker () =
    let rec loop () =
      match take () with
      | None -> ()
      | Some i ->
          let item = List.nth items i in
          let value = try f item with _ -> None in
          results.(i) <- value;
          loop ()
    in
    loop ()
  in
  let threads =
    List.init (min workers (max 1 (List.length items))) (fun _ ->
        Thread.create worker ())
  in
  List.iter Thread.join threads;
  List.filter_map Fun.id (Array.to_list results)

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

let pidfile_path () = Filename.concat (state_dir ()) "sing-box.pid"

let read_pidfile () =
  match read_file (pidfile_path ()) with
  | Some text -> int_of_string_opt (String.trim text)
  | None -> None

let pidfile_alive () =
  match read_pidfile () with
  | None -> false
  | Some pid ->
      pid > 0
      && (try Unix.kill pid 0; true with Unix.Unix_error _ -> false)

(* Pre-pidfile instances (started by older builds) have no pidfile
   but their command line contains our config path. Find them via
   /proc so an upgrade can reclaim the ports instead of failing to
   bind. Only processes whose cmdline names our config count. *)
let legacy_owned_pids () =
  let config_path = Filename.concat (state_dir ()) "sing-box.json" in
  try
    let dh = Unix.opendir "/proc" in
    Fun.protect
      ~finally:(fun () -> Unix.closedir dh)
      (fun () ->
        let rec loop acc =
          match Unix.readdir dh with
          | exception End_of_file -> acc
          | name -> (
              match int_of_string_opt name with
              | None -> loop acc
              | Some pid ->
                  let cmdline = "/proc/" ^ name ^ "/cmdline" in
                  let hit =
                    match read_file cmdline with
                    | None -> false
                    | Some text ->
                        let flat =
                          String.map
                            (fun c -> if c = '\000' then ' ' else c)
                            text
                        in
                        (* created process argv is [bin; run; -c; path] *)
                        (try
                           Unix.kill pid 0;
                           String.length flat > 0
                           && (let i = String.length flat - String.length config_path in
                               i >= 0
                               && String.sub flat i (String.length config_path)
                                  = config_path)
                         with Unix.Unix_error _ -> false)
                  in
                  loop (if hit then pid :: acc else acc))
        in
        loop [])
  with _ -> []

(* Terminate only the instance this plugin started (pidfile). A
   SIGKILL sweep by name would also kill a sing-box the user runs
   by hand. Returns true when a process was signalled. *)
let kill_own_sing_box () =
  match read_pidfile () with
  | None ->
      (match legacy_owned_pids () with
       | [] -> false
       | pids ->
           List.iter
             (fun pid ->
               (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ()))
             pids;
           let deadline = Unix.gettimeofday () +. 2. in
           let still pid =
             try Unix.kill pid 0; true with Unix.Unix_error _ -> false
           in
           while
             List.exists still pids && Unix.gettimeofday () < deadline
           do
             Unix.sleepf 0.05
           done;
           List.iter
             (fun pid ->
               if still pid then
                 (try Unix.kill pid Sys.sigkill
                  with Unix.Unix_error _ -> ()))
             pids;
           true)
  | Some pid ->
      let alive =
        try Unix.kill pid 0; true with Unix.Unix_error _ -> false
      in
      if alive then begin
        (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
        let deadline = Unix.gettimeofday () +. 2. in
        let still () =
          try Unix.kill pid 0; true with Unix.Unix_error _ -> false
        in
        while still () && Unix.gettimeofday () < deadline do
          Unix.sleepf 0.05
        done;
        if still () then
          (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
        let deadline = Unix.gettimeofday () +. 2. in
        while still () && Unix.gettimeofday () < deadline do
          Unix.sleepf 0.05
        done;
        (try Sys.remove (pidfile_path ()) with _ -> ());
        true
      end
      else begin
        (try Sys.remove (pidfile_path ()) with _ -> ());
        false
      end

(* Mutually-exclusive read-modify-write of the shared state file:
   the server and tui parts are concurrent processes, so a plain
   read/write pair can lose the other writer's update. The lock is
   a lockf on a sidecar file; on failure it degrades to unlocked
   (the atomic rename in write_state still prevents torn reads). *)
let update_state (f : state -> state) =
  let lock_path = state_path () ^ ".lock" in
  let fd =
    try Some (Unix.openfile lock_path [ Unix.O_WRONLY; Unix.O_CREAT ] 0o600)
    with _ -> None
  in
  (match fd with
   | Some fd -> (try Unix.lockf fd Unix.F_LOCK 0 with _ -> ())
   | None -> ());
  let result =
    try
      let before = read_state () in
      let after = f before in
      write_state after;
      after
    with _ -> read_state ()
  in
  (match fd with
   | Some fd ->
       (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
       (try Unix.close fd with _ -> ())
   | None -> ());
  result

(* ---------- sing-box lifecycle (shared by tui and server) ---------- *)

(* The old pgrep-sweep kill_sing_box was removed: it killed any
   sing-box the user ran by hand. All termination goes through
   kill_own_sing_box (pidfile, plus /proc legacy matching). *)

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
  if listening port && listening api_port && pidfile_alive () then true
  else begin
    (* A listener with no live pidfile is a foreign instance (or an
       old one from before pidfiles): never reuse it silently. *)
    let _ = kill_own_sing_box () in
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
      mkdir_p (state_dir ());
      (try
         let pfd =
           Unix.openfile (pidfile_path ())
             [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
             0o600
         in
         Fun.protect
           ~finally:(fun () -> Unix.close pfd)
           (fun () ->
             let text = string_of_int pid ^ "\n" in
             let _ =
               Unix.write_substring pfd text 0 (String.length text)
             in
             ())
       with _ -> ());
      let rec wait tries =
        if listening port && listening api_port then true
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
  end

(* ---------- subscription helpers for the addsub/testsub/dedupsubs
   tui commands (shared only with tui.ml; server.ml keeps its own
   full parser in outbound_of_uri) ---------- *)

let sub_starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let hex_val_sub c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
  | _ -> -1

let percent_decode_sub s =
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i < String.length s then
      if
        s.[i] = '%' && i + 2 < String.length s
        && hex_val_sub s.[i + 1] >= 0 && hex_val_sub s.[i + 2] >= 0
      then begin
        Buffer.add_char buf
          (Char.chr (hex_val_sub s.[i + 1] * 16 + hex_val_sub s.[i + 2]));
        go (i + 3)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let base64_decode_sub s =
  let value c =
    match c with
    | 'A' .. 'Z' -> Char.code c - Char.code 'A'
    | 'a' .. 'z' -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' -> Char.code c - Char.code '0' + 52
    | '+' | '-' -> 62
    | '/' | '_' -> 63
    | _ -> -1
  in
  let chars =
    List.init (String.length s) (String.get s)
    |> List.filter (fun c -> c <> ' ' && c <> '\n' && c <> '\r' && c <> '\t' && c <> '=')
  in
  if List.exists (fun c -> value c < 0) chars then None
  else
    let buf = Buffer.create (List.length chars * 3 / 4 + 3) in
    let rec go = function
      | a :: b :: c :: d :: rest ->
          let n =
            (value a lsl 18) lor (value b lsl 12) lor (value c lsl 6) lor value d
          in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
          Buffer.add_char buf (Char.chr (n land 0xff));
          go rest
      | [ a; b; c ] ->
          let n = (value a lsl 18) lor (value b lsl 12) lor (value c lsl 6) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff))
      | [ a; b ] ->
          let n = (value a lsl 18) lor (value b lsl 12) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff))
      | _ -> ()
    in
    go chars;
    Some (Buffer.contents buf)

let sub_scheme_of s =
  match String.index_opt s ':' with
  | Some i
    when i + 2 < String.length s && s.[i + 1] = '/' && s.[i + 2] = '/' ->
      Some (String.lowercase_ascii (String.sub s 0 i))
  | _ -> None

(* Split [s] on any char in [seps], trim, drop empties. *)
let split_multi_sub seps s =
  let buf = Buffer.create 32 in
  let acc = ref [] in
  let flush () =
    let item = String.trim (Buffer.contents buf) in
    Buffer.clear buf;
    if item <> "" then acc := item :: !acc
  in
  String.iter
    (fun c ->
      if String.contains seps c then flush () else Buffer.add_char buf c)
    s;
  flush ();
  List.rev !acc

let strip_quotes_sub s =
  let n = String.length s in
  if
    n >= 2
    && ((s.[0] = '"' && s.[n - 1] = '"') || (s.[0] = '\'' && s.[n - 1] = '\''))
  then String.sub s 1 (n - 2)
  else s

(* .env beside the tui executable (server's load_env_pairs order),
   falling back to cwd. Returns (path, lines) for the first file
   that exists; (cwd/.env, []) when neither exists. *)
let env_file_path () =
  let candidates =
    [
      Filename.concat (exe_dir ()) ".env";
      Filename.concat (Sys.getcwd ()) ".env";
    ]
  in
  match List.find_opt Sys.file_exists candidates with
  | Some p -> p
  | None -> List.nth candidates 1

let read_env_lines () =
  let path = env_file_path () in
  let lines =
    match read_file path with
    | None -> []
    | Some text ->
        (* keep line endings simple: split on \n, trim \r *)
        String.split_on_char '\n' text
        |> List.map (fun l ->
               let l =
                 if String.length l > 0 && l.[String.length l - 1] = '\r' then
                   String.sub l 0 (String.length l - 1)
                 else l
               in
               l)
  in
  (path, lines)

(* Parse KEY=VALUE pairs (last wins, same as server load_env_pairs). *)
let env_pairs_of_lines lines =
  let tbl = Hashtbl.create 16 in
  List.iter
    (fun raw ->
      let line = String.trim raw in
      if line <> "" && line.[0] <> '#' then
        match String.index_opt line '=' with
        | None -> ()
        | Some i ->
            let k = String.trim (String.sub line 0 i) in
            let v =
              String.trim (String.sub line (i + 1) (String.length line - i - 1))
              |> strip_quotes_sub
            in
            if k <> "" then Hashtbl.replace tbl k v)
    lines;
  tbl

let env_get tbl k =
  match Hashtbl.find_opt tbl k with
  | Some v when String.trim v <> "" -> Some (String.trim v)
  | _ -> None

(* Current subscriptions from .env: (urls, groups) with groups
   aligned by index (missing -> ""). *)
let current_subscriptions () =
  let _, lines = read_env_lines () in
  let tbl = env_pairs_of_lines lines in
  let urls =
    match env_get tbl "VPN_SUB_URLS" with
    | Some v -> split_multi_sub ",;" v
    | None -> []
  in
  let groups =
    match env_get tbl "VPN_SUB_GROUPS" with
    | Some v -> split_multi_sub ",;" v
    | None -> []
  in
  (urls, groups)

let group_at groups i =
  match List.nth_opt groups i with
  | Some g when g <> "" -> g
  | _ -> Printf.sprintf "订阅分组%d" (i + 1)

(* Rewrite .env: replace/add VPN_SUB_URLS and VPN_SUB_GROUPS lines,
   keep every other line verbatim. Writes via temp+rename, 0600.
   Returns the path written. *)
let write_subscriptions urls groups =
  let path, lines = read_env_lines () in
  let urls_s = String.concat "," urls in
  let groups_s = String.concat "," groups in
  let seen_urls = ref false in
  let seen_groups = ref false in
  let out =
    List.map
      (fun raw ->
        let line = String.trim raw in
        if line = "" || line.[0] = '#' then raw
        else
          match String.index_opt line '=' with
          | None -> raw
          | Some i ->
              let k = String.trim (String.sub line 0 i) in
              if k = "VPN_SUB_URLS" then begin
                seen_urls := true;
                "VPN_SUB_URLS=" ^ urls_s
              end
              else if k = "VPN_SUB_GROUPS" then begin
                seen_groups := true;
                "VPN_SUB_GROUPS=" ^ groups_s
              end
              else raw)
      lines
  in
  let out =
    (if !seen_urls then out else out @ [ "VPN_SUB_URLS=" ^ urls_s ])
  in
  let out =
    if !seen_groups then out else out @ [ "VPN_SUB_GROUPS=" ^ groups_s ]
  in
  (* drop trailing empty lines, then join *)
  let rec drop_tail = function
    | [] -> []
    | [ l ] when String.trim l = "" -> []
    | l :: rest -> l :: drop_tail rest
  in
  let text = String.concat "\n" (drop_tail out) ^ "\n" in
  let tmp = path ^ ".tmp." ^ string_of_int (Unix.getpid ()) in
  let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600 in
  (try
     let rec write_all off =
       if off < String.length text then begin
         let n = Unix.write_substring fd text off (String.length text - off) in
         write_all (off + n)
       end
     in
     write_all 0;
     (try Unix.fchmod fd 0o600 with _ -> ());
     (try Unix.fsync fd with _ -> ())
   with _ -> ());
  Unix.close fd;
  Unix.rename tmp path;
  path

let fetch_subscription url =
  let code, body =
    run_cmd_capture [| "curl"; "-fsSL"; "--max-time"; "30"; url |]
  in
  if code = 0 && String.trim body <> "" then Some body else None

let bogus_keywords_sub =
  [
    "剩余流量"; "到期"; "官网"; "套餐"; "网址"; "重置";
    "expire"; "traffic"; "telegram"; "t.me/";
  ]

let contains_ci_sub s sub =
  let contains hc nc =
    let lh = String.length hc and ln = String.length nc in
    if ln = 0 then true
    else if ln > lh then false
    else
      let rec go i =
        if i + ln > lh then false
        else if String.sub hc i ln = nc then true
        else go (i + 1)
      in
      go 0
  in
  contains (String.lowercase_ascii s) (String.lowercase_ascii sub)

let is_bogus_label_sub label =
  List.exists (fun kw -> contains_ci_sub label kw) bogus_keywords_sub

(* Display name of a node URI (fragment, percent-decoded), else scheme. *)
let sub_node_name uri =
  match String.index_opt uri '#' with
  | Some i when i + 1 < String.length uri ->
      percent_decode_sub
        (String.sub uri (i + 1) (String.length uri - i - 1))
  | _ -> (
      match sub_scheme_of uri with Some s -> s | None -> uri)

(* Host:port of a node URI (authority after '@'), for identity keys
   and display. Never returns credentials. *)
let sub_hostport uri =
  match sub_scheme_of uri with
  | None -> ""
  | Some scheme ->
      let rest =
        String.sub uri (String.length scheme + 3)
          (String.length uri - String.length scheme - 3)
      in
      let authority =
        match String.index_opt rest '/' with
        | Some i -> String.sub rest 0 i
        | None -> rest
      in
      match String.rindex_opt authority '@' with
      | Some at ->
          String.sub authority (at + 1) (String.length authority - at - 1)
      | None -> authority

(* Identity key for dedup: scheme://hostport plus userinfo when it
   carries no password separator visible here. The full duplicate
   decision in testsub merges by this key, so the same server under
   two names in one subscription collapses to one node. *)
let sub_identity_key uri =
  let scheme =
    match sub_scheme_of uri with Some s -> s | None -> ""
  in
  let hp = sub_hostport uri in
  (* userinfo only for ss/vless-style where it is not a password;
     keep it simple: full uri minus fragment when short, else
     scheme+hostport. Passwords stay out of logs either way. *)
  let _ = scheme in
  hp

let extract_node_uris_sub text =
  let trimmed = String.trim text in
  let lines =
    String.split_on_char '\n' trimmed |> List.map String.trim
  in
  let candidates =
    if List.exists (fun l -> sub_scheme_of l <> None) lines then lines
    else
      (match base64_decode_sub trimmed with
       | Some decoded ->
           String.split_on_char '\n' decoded |> List.map String.trim
       | None -> lines)
  in
  List.filter
    (fun l ->
      match sub_scheme_of l with
      | Some ("vless" | "vmess" | "trojan" | "ss" | "hysteria2" | "hy2") ->
          not (is_bogus_label_sub (sub_node_name l))
      | _ -> false)
    candidates

(* sing-box JSON subscription: returns the raw outbound objects
   (type != selector/urltest/direct/block/dns). *)
let extract_json_outbounds_sub text =
  match Json.parse text with
  | Ok obj -> (
      match Json.find "outbounds" obj with
      | Some (Json.Array items) ->
          List.filter_map
            (function
              | Json.Object fields as o -> (
                  match List.assoc_opt "type" fields with
                  | Some
                      (Json.String
                         ("direct" | "block" | "dns" | "selector" | "urltest")) ->
                      None
                  | Some (Json.String _) -> Some o
                  | _ -> None)
              | _ -> None)
            items
      | _ -> [])
  | Error _ -> []

(* A free loopback port (bind 0, read back). *)
let free_port_sub () =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close sock)
    (fun () ->
      Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
      match Unix.getsockname sock with
      | Unix.ADDR_INET (_, port) -> port
      | _ -> 0)

let port_listening_sub port =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> try Unix.close sock with _ -> ())
    (fun () ->
      Unix.set_nonblock sock;
      try
        Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
        true
      with
      | Unix.Unix_error (Unix.EINPROGRESS, _, _) -> (
          match Unix.select [] [ sock ] [] 0.3 with
          | _, _ :: _, _ -> Unix.getsockopt_error sock = None
          | _ -> false)
      | Unix.Unix_error _ -> false)

(* Start a throwaway sing-box instance for [config_path] on the
   given ports, probe-only. Owns its pid in [pid_path]; caller must
   kill via kill_pid_file. Returns true when both ports listen. *)
let start_temp_sing_box ~bin ~config_path ~log_path ~pid_path ~port ~api_port =
  let listening p = port_listening_sub p in
  if listening port && listening api_port then true
  else
    try
      let log_fd =
        Unix.openfile log_path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ] 0o600
      in
      let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
      let pid =
        Unix.create_process bin [| bin; "run"; "-c"; config_path |] devnull
          log_fd log_fd
      in
      Unix.close log_fd;
      Unix.close devnull;
      (try
         let pfd =
           Unix.openfile pid_path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
         in
         Fun.protect
           ~finally:(fun () -> Unix.close pfd)
           (fun () ->
             let text = string_of_int pid ^ "\n" in
             ignore (Unix.write_substring pfd text 0 (String.length text)))
       with _ -> ());
      let rec wait tries =
        if listening port && listening api_port then true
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

let kill_pid_file pid_path =
  match read_file pid_path with
  | None -> false
  | Some text -> (
      match int_of_string_opt (String.trim text) with
      | None -> false
      | Some pid when pid <= 0 -> false
      | Some pid ->
          let alive () =
            try Unix.kill pid 0; true with Unix.Unix_error _ -> false
          in
          if alive () then begin
            (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
            let deadline = Unix.gettimeofday () +. 2. in
            while alive () && Unix.gettimeofday () < deadline do
              Unix.sleepf 0.05
            done;
            if alive () then
              (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
            let deadline = Unix.gettimeofday () +. 2. in
            while alive () && Unix.gettimeofday () < deadline do
              Unix.sleepf 0.05
            done;
            (try Sys.remove pid_path with _ -> ());
            true
          end
          else begin
            (try Sys.remove pid_path with _ -> ());
            false
          end)
