(* cli/src/services/port-owner.ts (2.6.6): best effort naming of
   the process listening on a TCP port so a failed managed-service
   bind can say who holds it, plus the Windows reserved-range and
   remedy wording. Unix reads lsof + ps; the Windows parsers are
   pure so their shapes stay locked on any platform. *)

let trim = String.trim

let split_ws text =
  String.split_on_char ' ' text
  |> List.concat_map (String.split_on_char '\t')
  |> List.filter (fun part -> part <> "")

let digits text =
  text <> ""
  && String.for_all (fun c -> c >= '0' && c <= '9') text

(* lsof shows wildcard listeners as `*`; those also hold the port
   for any specific address. *)
let matches address hostname =
  let strip_brackets host =
    let n = String.length host in
    if n >= 2 && host.[0] = '[' && host.[n - 1] = ']' then
      String.sub host 1 (n - 2)
    else host
  in
  match hostname with
  | None -> true
  | Some hostname ->
      let host = strip_brackets hostname in
      address = "*"
      || strip_brackets address = host
      || (host = "localhost"
          && (address = "127.0.0.1" || address = "::1"))

(* lsof -Fpn rows: p<pid> then n<address> lines. *)
let listeners output =
  let found = ref [] in
  let pid = ref None in
  List.iter
    (fun line ->
      if String.length line > 1 && line.[0] = 'p' then
        pid := Some (String.sub line 1 (String.length line - 1))
      else if String.length line > 1 && line.[0] = 'n' then
        match !pid with
        | Some pid ->
            let name = String.sub line 1 (String.length line - 1) in
            let address =
              match String.rindex_opt name ':' with
              | Some i -> String.sub name 0 i
              | None -> name
            in
            found := (pid, address) :: !found
        | None -> ())
    (String.split_on_char '\n' output);
  List.rev !found

(* netstat -ano rows are protocol, local address, foreign address,
   state and PID. The state is localized, but a listening socket's
   foreign port is always 0. Wildcard addresses become `*`, as
   lsof prints them. *)
let windows_listeners output =
  String.split_on_char '\n' output
  |> List.filter_map (fun line ->
         match split_ws (trim line) with
         | "TCP" :: local :: foreign :: (_ :: _ as rest) ->
             let pid = List.nth rest (List.length rest - 1) in
             if
               (not (String.ends_with ~suffix:":0" foreign))
               || not (digits pid)
             then None
             else (
               match String.rindex_opt local ':' with
               | None -> None
               | Some i ->
                   let address = String.sub local 0 i in
                   let address =
                     let n = String.length address in
                     if n >= 2 && address.[0] = '[' && address.[n - 1] = ']'
                     then String.sub address 1 (n - 2)
                     else address
                   in
                   let address =
                     if address = "0.0.0.0" || address = "::" then "*"
                     else address
                   in
                   Some
                     ( pid,
                       String.sub local (i + 1)
                         (String.length local - i - 1),
                       address ))
         | _ -> None)

(* Windows refuses to bind a port in one of its excluded ranges
   (Hyper-V, WinNAT, WSL), and Bun reports that as EADDRINUSE, so
   a reserved port looks like one another process holds. Match
   only the rows of numbers: netsh localizes its headings.
   Returns the range, like "19405-19504". *)
let reserved_range output port =
  String.split_on_char '\n' output
  |> List.find_map (fun line ->
         match split_ws (trim line) with
         | [ start; finish ] | [ start; finish; "*" ]
           when digits start && digits finish ->
             let lo = int_of_string start and hi = int_of_string finish in
             if lo <= port && port <= hi then
               Some (if start = finish then start else start ^ "-" ^ finish)
             else None
         | _ -> None)

let configure_remedy =
  "Configure another port with `opencode service set port <port>` and \
   start the service again."

(* What to do about a port the service can't bind. On Windows the
   usual holder is an OpenCode server that stopped responding, so
   a new service can't take it over; name the process to end,
   since few users know about taskkill. *)
let remedy ?(platform = Platform.node_platform) owner =
  let holder =
    match owner with
    | Some text when String.starts_with ~prefix:"PID " text ->
        let rest = String.sub text 4 (String.length text - 4) in
        let pid, image =
          match String.index_opt rest ' ' with
          | Some i ->
              let pid = String.sub rest 0 i in
              let tail =
                String.sub rest (i + 1) (String.length rest - i - 1)
              in
              let image =
                if
                  String.length tail >= 2
                  && tail.[0] = '('
                  && tail.[String.length tail - 1] = ')'
                then
                  Some (String.sub tail 1 (String.length tail - 2))
                else None
              in
              (pid, image)
          | None -> (rest, None)
        in
        if digits pid then Some (pid, image) else None
    | _ -> None
  in
  let image = Option.bind holder snd in
  let opencode_image image =
    let lower = String.lowercase_ascii image in
    String.ends_with ~suffix:".exe" lower
    &&
    let stem = String.sub lower 0 (String.length lower - 4) in
    stem = "bun" || String.starts_with ~prefix:"opencode" stem
  in
  if
    platform <> "win32"
    || (match image with Some image -> not (opencode_image image) | None -> false)
  then configure_remedy
  else
    let configure =
      "configure another port with `opencode service set port <port>`. \
       Then start the service again."
    in
    match holder with
    | None ->
        "If an OpenCode process stopped responding, end opencode.exe, \
         opencode-cli.exe or bun.exe in Task Manager's Details tab, or "
        ^ configure
    | Some (pid, image) ->
        let end_it =
          Printf.sprintf
            "end it in Task Manager's Details tab or with `taskkill /PID %s \
             /F`"
            pid
        in
        (* Without the image name (tasklist failed), the PID may or
           may not be OpenCode. *)
        if image = None || image = Some "bun.exe" then
          Printf.sprintf
            "If it is an OpenCode process that stopped responding, %s; \
             otherwise %s"
            end_it configure
        else
          Printf.sprintf
            "It is likely an OpenCode process that stopped responding: %s, \
             or %s"
            end_it configure

let run_capture argv =
  try
    let out_r, out_w = Unix.pipe ~cloexec:true () in
    let devnull = Platform.Process.open_devnull [ Unix.O_RDONLY ] in
    let pid =
      Platform.Process.create_process_env argv.(0) argv
        (Platform.Process.noninteractive_env (Unix.environment ()))
        devnull out_w out_w
    in
    Unix.close devnull;
    Unix.close out_w;
    let channel = Unix.in_channel_of_descr out_r in
    let buf = Buffer.create 4096 in
    (try
       while Buffer.length buf < 1024 * 1024 do
         Buffer.add_channel buf channel 4096
       done
     with End_of_file -> ());
    close_in channel;
    match snd (Unix.waitpid [] pid) with
    | Unix.WEXITED 0 -> trim (Buffer.contents buf)
    | _ -> ""
  with _ -> ""

let collapse_ws text =
  split_ws text |> String.concat " "

(* describe: name the listener, "PID <pid> (<command>)" with the
   command collapsed and capped at 200 chars, or bare "PID <pid>"
   when ps has nothing. *)
let describe ?hostname port =
  let output =
    run_capture
      [|
        "lsof"; "-nP"; Printf.sprintf "-iTCP:%d" port; "-sTCP:LISTEN";
        "-Fpn";
      |]
  in
  match
    listeners output
    |> List.find_opt (fun (_, address) -> matches address hostname)
  with
  | None -> None
  | Some (pid, _) ->
      let command =
        collapse_ws (run_capture [| "ps"; "-o"; "command="; "-p"; pid |])
      in
      if command = "" then Some ("PID " ^ pid)
      else
        let command =
          if String.length command > 200 then
            String.sub command 0 199 ^ "\xe2\x80\xa6"
          else command
        in
        Some (Printf.sprintf "PID %s (%s)" pid command)

(* server-process.ts bind failure wording. *)
let managed_message ~port ~hostname ?owner ?range () =
  match range with
  | Some range ->
      Printf.sprintf
        "Managed service port %d on %s is in a range Windows reserves \
         (%s). %s"
        port hostname range configure_remedy
  | None ->
      Printf.sprintf "Managed service port %d on %s is already in use by %s. %s"
        port hostname
        (Option.value owner ~default:"another process")
        (remedy owner)
