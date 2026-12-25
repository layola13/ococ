(* panels-async: Plugin_sdk.dialog_loading protocol.
   Slow work presents a loading dialog immediately, Esc
   cancels the wait while work still runs (and no stale
   dialog_clear is emitted afterwards), completion emits a
   seq-scoped dialog_clear, fast work never flashes. *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let repo =
  let rec go dir depth =
    if
      Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
      && Sys.file_exists (Filename.concat dir "dune-project")
    then dir
    else if depth = 0 then failwith "repo root not found"
    else go (Filename.dirname dir) (depth - 1)
  in
  go (Sys.getcwd ()) 8

let plugin_source =
  {|
open Plugin_sdk
let command slash run =
  { (default_tui_command ~key:slash) with
    id = Some slash; title = Some slash;
    slash_name = Some slash; run = (fun _ -> run ()) }
let () =
  serve_tui
    { id = "async-test";
      commands =
        [ command "slow"
            (fun () ->
              match
                dialog_loading ~title:"Slow"
                  (fun () -> Thread.delay 2.0; "done")
              with
              | Some value -> Ok [ value ]
              | None -> Ok [ "cancelled" ]);
          command "fast"
            (fun () ->
              match dialog_loading ~title:"Fast" (fun () -> "quick") with
              | Some value -> Ok [ value ]
              | None -> Ok [ "cancelled" ]) ];
      toasts = []; slots = []; slot_texts = [];
      on_cleanup = (fun () -> ()) }
|}

let () =
  let root = Filename.temp_file "panels-async" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let write name content =
    let oc = open_out (Filename.concat root name) in
    output_string oc content;
    close_out oc
  in
  write "main.ml" plugin_source;
  let cmd =
    Printf.sprintf
      "cd %s && cp %s %s . && ocamlopt -thread -o plugin \
       unix.cmxa threads.cmxa str.cmxa json.ml plugin_sdk.ml main.ml"
      (Filename.quote root)
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
  in
  check "plugin compiles" (Sys.command cmd = 0);
  let ic, oc =
    Unix.open_process_args
      (Filename.concat root "plugin")
      [| Filename.concat root "plugin" |]
  in
  let send line =
    output_string oc (line ^ "\n");
    flush oc
  in
  let read_timeout seconds =
    let fd = Unix.descr_of_in_channel ic in
    match Unix.select [ fd ] [] [] seconds with
    | [], _, _ -> None
    | _ -> ( try Some (input_line ic) with End_of_file -> None)
  in
  let read_line () =
    match read_timeout 5.0 with
    | Some line -> line
    | None -> failwith "timeout reading plugin"
  in
  let ready = read_line () in
  check "ready" (contains ready "\"ready\"");
  (* fast: no dialog flash, straight dispatch_result *)
  let t0 = Unix.gettimeofday () in
  send {|{"type":"dispatch","id":"fast"}|};
  let line = read_line () in
  check "fast no dialog" (contains line "dispatch_result");
  check "fast value" (contains line "quick");
  check "fast instant" (Unix.gettimeofday () -. t0 < 1.0);
  (* slow + Esc: loading dialog first, cancel settles fast *)
  let t0 = Unix.gettimeofday () in
  send {|{"type":"dispatch","id":"slow"}|};
  let line = read_line () in
  check "loading dialog" (contains line "\"dialog\"");
  check "loading title" (contains line "Slow");
  check "loading immediate" (Unix.gettimeofday () -. t0 < 1.0);
  send {|{"type":"dialog_result","seq":1,"value":null}|};
  let line = read_line () in
  check "cancel settles" (contains line "cancelled");
  check "cancel fast" (Unix.gettimeofday () -. t0 < 1.5);
  (* no stale dialog_clear after the abandoned work settles *)
  Thread.delay 2.2;
  check "no stale clear" (read_timeout 0.3 = None);
  (* slow to completion: seq-scoped dialog_clear, then result *)
  send {|{"type":"dispatch","id":"slow"}|};
  let line = read_line () in
  check "loading dialog 2" (contains line "\"dialog\"");
  let clear = read_line () in
  check "dialog_clear" (contains clear "dialog_clear");
  check "clear carries seq" (contains clear "\"seq\"");
  send {|{"type":"dialog_result","seq":2,"value":null}|};
  let line = read_line () in
  check "slow value" (contains line "done");
  ignore (Unix.close_process (ic, oc));
  print_endline "test_panels_async ok"
