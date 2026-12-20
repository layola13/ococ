(* Notty_unix face stub: lib/tui.ml reaches only
   [winsize Unix.stdout]. The real notty reads the tty
   winsize; here the host injects it through the TUI_WINSIZE
   environment variable ("<width>,<height>"), unset or
   malformed meaning None (the non-tty fallback). The SLA
   harness injects the same values as Option<TuSize>. *)

let winsize _fd =
  match Sys.getenv_opt "TUI_WINSIZE" with
  | None -> None
  | Some value -> (
      match String.split_on_char ',' value with
      | [ w; h ] -> (
          try Some (int_of_string w, int_of_string h)
          with _ -> None)
      | _ -> None)
