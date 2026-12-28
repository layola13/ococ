(* Lite line home: the default lite entry point.

   The full TUI home (Tui_app home screen + dialogs) faults in
   ~960 kB of Tui_app text plus Tui_wiring/Tui_screens pages and
   the whole startup context (config, sqlite preload, catalog
   machinery) before the user has typed anything; at idle that
   working set is most of what keeps lite above the 10 MiB line
   (docs/LITE-STAGE0.md stage 3 item 5).  The line home is a
   cooked-mode prompt that touches none of it: no Tui_app, no
   load_context, no catalog.  The first submitted line hands off
   to the normal root TUI as its startup prompt, which
   auto-submits into the regular transcript, so dialogue, tools,
   permissions and every slash command behave exactly as in the
   full frontend from that point on.  Slash lines pass through
   the same way (the composer's own submit dispatches them).

   Opt out with OPENCODE_LITE_LINE_HOME=0; --session/--continue/
   --prompt/--server and non-tty stdio skip it entirely (the
   caller checks those). *)

type action =
  | Submit of string
  | Quit
  | Help
  | Reprompt

let classify line =
  let text = String.trim line in
  match text with
  | "" -> Reprompt
  | "/quit" | "/exit" | "/q" -> Quit
  | "/help" -> Help
  | _ -> Submit text

let enabled () =
  match Sys.getenv_opt "OPENCODE_LITE_LINE_HOME" with
  | Some ("0" | "false" | "no" | "off") -> false
  | _ -> true

let help_text =
  "Lite line home: type a prompt and press Enter to start the\n\
   conversation in the full transcript.  Slash commands work\n\
   too and open in the transcript (/model, /connect, /sessions,\n\
   ...).  /quit or Ctrl-D exits here.\n\
   The full home screen is still available:\n\
   OPENCODE_LITE_LINE_HOME=0 opencode\n\
   (--continue, --session and --prompt also skip this prompt.)\n"

(* Read one cooked-mode line byte by byte.  Byte-wise reads keep
   any pasted remainder in the kernel tty queue, so lines after
   the first reach the TUI untouched when we hand off; channel
   buffering (input_line) would swallow them.  While waiting,
   report idle ticks so the GC policy can compact/trim the
   startup churn pages exactly as it does under the TUI loop --
   otherwise they stay resident for the whole idle stretch.
   Returns [None] on EOF with an empty line. *)
let read_line () =
  let buf = Buffer.create 128 in
  let byte = Bytes.create 1 in
  let last_activity = ref (Unix.gettimeofday ()) in
  let rec loop () =
    match Unix.select [ Unix.stdin ] [] [] 0.5 with
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ()
    | [], _, _ ->
        Gc_policy.idle_tick
          ~idle_for:(Unix.gettimeofday () -. !last_activity);
        loop ()
    | _ -> (
        match Unix.read Unix.stdin byte 0 1 with
        | 0 ->
            if Buffer.length buf = 0 then None
            else Some (Buffer.contents buf)
        | _ -> (
            last_activity := Unix.gettimeofday ();
            match Bytes.get byte 0 with
            | '\n' -> Some (Buffer.contents buf)
            | '\r' -> loop ()
            | c ->
                Buffer.add_char buf c;
                loop ())
        | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ())
  in
  loop ()

(* Show the line home and return the first submitted prompt, or
   [None] when the user quits here.  Caller guarantees stdin and
   stdout are ttys. *)
let run ~directory =
  Printf.printf "opencode lite\n%s\n" directory;
  print_string
    "Type a prompt and press Enter. /help for commands, /quit to exit.\n";
  (* Startup churn (argv parse, deps gate, path setup) faulted in
     one-off pages; ask the idle policy to hand them back once
     the user has been quiet, same as the TUI startup path. *)
  Gc_policy.request_compact ();
  Sys.catch_break true;
  Fun.protect
    ~finally:(fun () -> Sys.catch_break false)
    (fun () ->
      let rec loop () =
        print_string "> ";
        flush stdout;
        match read_line () with
        | exception Sys.Break ->
            print_newline ();
            loop ()
        | None ->
            print_newline ();
            None
        | Some line -> (
            match classify line with
            | Reprompt -> loop ()
            | Quit -> None
            | Help ->
                print_string help_text;
                loop ()
            | Submit text -> Some text)
      in
      loop ())
