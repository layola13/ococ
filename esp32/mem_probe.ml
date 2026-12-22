(* Offline memory probe for the esp32 text host: builds the host (no
   network), reports the GC heap and the process peak RSS so a change
   can be measured without the free-model gateway. Usage:
   probe.exe <root>  (samples its own VmHWM through /proc/self). *)

open Ocaml_opencode_lib

let peak_rss_kb () =
  try
    let ic = open_in "/proc/self/status" in
    let rec loop () =
      match input_line ic with
      | line ->
          let found =
            if String.length line > 6 && String.sub line 0 6 = "VmHWM:"
            then
              Some
                (int_of_string
                   (String.trim
                      (String.sub line 6 (String.length line - 6 - 2))))
            else None
          in
          (match found with Some _ as v -> close_in_noerr ic; v | None -> loop ())
      | exception End_of_file -> close_in_noerr ic; None
    in
    Option.value (loop ()) ~default:0
  with _ -> 0

let report label () =
  let s = Gc.stat () in
  let w = Sys.word_size / 8 in
  Printf.printf
    "%-22s heap=%.2f MiB live=%.2f MiB top=%.2f MiB peak_rss=%d MiB\n%!"
    label
    (float s.Gc.heap_words *. float w /. 1048576.)
    (float s.Gc.live_words *. float w /. 1048576.)
    (float s.Gc.top_heap_words *. float w /. 1048576.)
    (peak_rss_kb () / 1024)

let () =
  let root = Sys.argv.(1) in
  report "process-start" ();
  let host = Esp32_host.create ~root ~cwd:root () in
  report "after host create" ();
  ignore host;
  report "after drop" ();
  Gc.compact ();
  report "after compact" ()
