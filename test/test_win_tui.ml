open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("win_tui: " ^ name)

(* A typical conhost/Windows Terminal default input mode:
   processed|line|echo|window|mouse|insert|quick-edit|extended
   |auto-position. *)
let default_in_mode =
  0x0001 lor 0x0002 lor 0x0004 lor 0x0008 lor 0x0010 lor 0x0020
  lor 0x0040 lor 0x0080 lor 0x0100

let has mode bit = mode land bit <> 0

let () =
  (* Console mode transforms (pure: verifiable on Linux). *)
  let raw =
    Platform.Terminal.windows_input_mode Platform.Terminal.Raw_no_isig default_in_mode
  in
  check "raw clears line" (not (has raw Platform.Terminal.enable_line_input));
  check "raw clears echo" (not (has raw Platform.Terminal.enable_echo_input));
  check "raw clears processed (ctrl+c is a byte)"
    (not (has raw Platform.Terminal.enable_processed_input));
  check "raw sets VT input"
    (has raw Platform.Terminal.enable_virtual_terminal_input);
  (* Mouse capture (focus lag fix): quick-edit off so the
     click that refocuses a legacy conhost window cannot start
     a selection that pauses output; mouse/window/extended on.
     Insert/auto-position bits stay as configured. *)
  check "raw clears quick-edit"
    (not (has raw Platform.Terminal.enable_quick_edit_mode));
  check "raw sets mouse/window/extended"
    (has raw Platform.Terminal.enable_mouse_input
    && has raw Platform.Terminal.enable_window_input
    && has raw Platform.Terminal.enable_extended_flags);
  check "raw keeps insert/auto-position bits"
    (raw land 0x0120 = default_in_mode land 0x0120);
  let raw_isig =
    Platform.Terminal.windows_input_mode Platform.Terminal.Raw_isig default_in_mode
  in
  check "raw_isig keeps processed"
    (has raw_isig Platform.Terminal.enable_processed_input);
  check "raw_isig clears line/echo, sets VT"
    (not (has raw_isig Platform.Terminal.enable_line_input)
    && not (has raw_isig Platform.Terminal.enable_echo_input)
    && has raw_isig Platform.Terminal.enable_virtual_terminal_input);
  let echo_off =
    Platform.Terminal.windows_input_mode Platform.Terminal.Echo_off default_in_mode
  in
  check "echo_off keeps line/processed, no VT input"
    (has echo_off Platform.Terminal.enable_line_input
    && has echo_off Platform.Terminal.enable_processed_input
    && not (has echo_off Platform.Terminal.enable_echo_input)
    && not (has echo_off Platform.Terminal.enable_virtual_terminal_input));
  check "echo_off leaves mouse/quick-edit as configured"
    (echo_off land 0x01f8 = default_in_mode land 0x01f8);
  let no_cr =
    Platform.Terminal.windows_input_mode Platform.Terminal.No_cr_translation
      default_in_mode
  in
  check "no_cr adds VT input + mouse capture, keeps line/echo"
    (has no_cr Platform.Terminal.enable_virtual_terminal_input
    && has no_cr Platform.Terminal.enable_line_input
    && has no_cr Platform.Terminal.enable_echo_input
    && has no_cr Platform.Terminal.enable_mouse_input
    && not (has no_cr Platform.Terminal.enable_quick_edit_mode));
  let out_mode = Platform.Terminal.windows_output_mode 0x0003 in
  check "output sets VT processing, keeps auto-return bit as-is"
    (has out_mode Platform.Terminal.enable_virtual_terminal_processing
    && not (has out_mode Platform.Terminal.disable_newline_auto_return)
    && Platform.Terminal.windows_output_mode
         (0x0003 lor Platform.Terminal.disable_newline_auto_return)
       land Platform.Terminal.disable_newline_auto_return
       <> 0);
  check "controlling terminal path"
    (Platform.Terminal.controlling_terminal_path
     = if Platform.is_windows then "CONIN$" else "/dev/tty");
  check "strip_line_cr identity on POSIX / strips on Windows"
    (Platform.Terminal.strip_line_cr "secret\r"
     = if Platform.is_windows then "secret" else "secret\r");
  check "strip_line_cr keeps plain line"
    (Platform.Terminal.strip_line_cr "secret" = "secret");

  (* Enter is CR on a Windows console (VT input): it must submit,
     LF (ctrl+j) must stay a newline, in both decoders. *)
  check "mini CR is Enter" (Mini.decode_keys "\r" = [ Mini.Enter ]);
  check "mini LF is Newline" (Mini.decode_keys "\n" = [ Mini.Newline ]);
  check "mini CRLF is one Enter"
    (Mini.decode_keys "\r\n" = [ Mini.Enter ]);
  check "mini CR CR is two Enters"
    (Mini.decode_keys "\r\r" = [ Mini.Enter; Mini.Enter ]);
  check "mini ctrl+c byte" (Mini.decode_keys "\003" = [ Mini.Ctrl_c ]);
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "\r";
  (match Tui_notty.decoder_next decoder with
   | Some event -> check "main CR is return" (Tui_notty.is_return event)
   | None -> check "main CR decoded" false);
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "\n";
  (match Tui_notty.decoder_next decoder with
   | Some event ->
       check "main LF is newline, not return"
         (Tui_notty.is_newline event && not (Tui_notty.is_return event))
   | None -> check "main LF decoded" false);

  (* Cooked-console Enter flushes the typed line as CRLF in
     one read (run 52080689112: "/cxu-replay\r\n", 13B): one
     Enter key must decode to one event, or the queued LF
     selects the first row of the dialog the CR just opened
     (event_key_string maps LF to "return"). CR CR stays two
     Enter presses; CRLF inside bracketed paste is pasted
     text and merges to a single LF newline (Windows
     clipboard CRLF must not double every pasted line). *)
  let drain decoder =
    let rec go acc =
      match Tui_notty.decoder_next decoder with
      | Some event -> go (event :: acc)
      | None -> List.rev acc
    in
    go []
  in
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "/cxu-replay\r\n";
  let events = drain decoder in
  check "CRLF slash line is one Enter"
    (List.length events = 12
    && Tui_notty.is_return (List.nth events 11));
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "\r\r";
  check "CR CR is two Enters" (List.length (drain decoder) = 2);
  let decoder = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed decoder "\027[200~a\r\nb\027[201~";
  let events = drain decoder in
  (* Paste Start, a, LF, b, Paste End: the pasted CRLF
     merges to one LF newline event. *)
  check "paste CRLF merges to one LF newline"
    (List.length events = 5
    && Tui_notty.is_newline (List.nth events 2)
    && not (Tui_notty.is_return (List.nth events 2)));

  (* Platform.Process.select readiness for non-socket fds: a regular file
     and the null device are readable immediately on every
     platform (Windows Unix.select would raise on both). *)
  let tmp = Filename.temp_file "win-tui" ".txt" in
  let oc = open_out tmp in
  output_string oc "x";
  close_out oc;
  let fd = Unix.openfile tmp [ Unix.O_RDONLY ] 0 in
  let readable, _, _ = Platform.Process.select [ fd ] [] [] 0. in
  check "select regular file readable" (readable = [ fd ]);
  Unix.close fd;
  Sys.remove tmp;
  let devnull = Platform.Process.open_devnull [ Unix.O_RDONLY ] in
  let readable, _, _ = Platform.Process.select [ devnull ] [] [] 0. in
  check "select devnull readable" (readable = [ devnull ]);
  Unix.close devnull;
  (* An idle pipe times out empty instead of raising. *)
  let pipe_r, pipe_w = Unix.pipe ~cloexec:true () in
  let readable, _, _ = Platform.Process.select [ pipe_r ] [] [] 0.05 in
  check "select idle pipe timeout" (readable = []);
  ignore (Unix.write pipe_w (Bytes.of_string "\r") 0 1);
  let readable, _, _ = Platform.Process.select [ pipe_r ] [] [] 1. in
  check "select pipe readable after write" (readable = [ pipe_r ]);
  Unix.close pipe_r;
  Unix.close pipe_w;

  (* Term_mode on a non-tty: POSIX create raises exactly like
     tcgetattr did; Windows captures no console and apply/
     restore are no-ops, so line prompts keep working. *)
  let pipe_r, pipe_w = Unix.pipe ~cloexec:true () in
  (match
     Platform.Terminal.create pipe_r ~windows:Platform.Terminal.Echo_off (fun tc ->
         { tc with Unix.c_echo = false })
   with
   | mode ->
       check "term_mode non-tty only on windows" Platform.is_windows;
       Platform.Terminal.apply mode;
       Platform.Terminal.restore mode
   | exception Unix.Unix_error _ ->
       check "term_mode non-tty raises on POSIX" (not Platform.is_windows));
  Unix.close pipe_r;
  Unix.close pipe_w;

  (* Focus reports (mode 1004, now actually enabled at term
     creation): focus-out/in drive the focused signal and
     focus-in flags a full repaint for the next draw. *)
  let decoder = Tui_notty.create_input_decoder () in
  ignore (Tui_notty.take_focus_repaint ());
  Tui_notty.decoder_feed decoder "\027[O";
  check "focus-out clears focused"
    (Tui_notty.terminal_focused_value () = Some false);
  check "focus-out no repaint" (not (Tui_notty.take_focus_repaint ()));
  Tui_notty.decoder_feed decoder "\027[I";
  check "focus-in sets focused"
    (Tui_notty.terminal_focused_value () = Some true);
  check "focus-in flags repaint" (Tui_notty.take_focus_repaint ());

  (* Motion flood coalescing: 2000 any-event hover reports in
     one feed collapse to a single queued Hover (latest
     position), and a key after the flood is next, not buried
     behind 2000 motion events. *)
  let decoder = Tui_notty.create_input_decoder () in
  let flood = Buffer.create 32768 in
  for i = 1 to 2000 do
    Buffer.add_string flood
      (Printf.sprintf "\027[<35;%d;%dM" (i mod 160 + 1) (i mod 45 + 1))
  done;
  Buffer.add_string flood "x";
  Tui_notty.decoder_feed decoder (Buffer.contents flood);
  (match Tui_notty.decoder_next decoder with
   | Some (`Hover (x, y)) ->
       check "hover flood coalesced to latest"
         (x = 2000 mod 160 && y = 2000 mod 45)
   | _ -> check "hover flood coalesced to latest" false);
  (match Tui_notty.decoder_next decoder with
   | Some (`Key (`ASCII 'x', _)) -> ()
   | _ -> check "key after hover flood is next" false);
  check "nothing left after flood+key"
    (Tui_notty.decoder_next decoder = None);
  print_endline "test_win_tui ok"
