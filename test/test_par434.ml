(* par434: composer/home parity vs opencode v2.6.6 (read as
   text only).

   - prompt/history.tsx usePromptHistory.move bounds-checks only
     [next]: a stale index past the oldest entry (history shrank
     under it) reads entries.at(index) as undefined, so a
     non-empty prompt is refused but an empty one steps back
     into range instead of sticking forever.
   - prompt/directory-completion.ts directoryRecentValue is
     path.relative(home, directory), which resolves relative
     (or empty) sides against the cwd first.
   - component/prompt/autocomplete.tsx expandDirectory: the
     directory branch appends path.sep, the reference branch a
     fixed "/". *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par434: " ^ name)

let entry text : Tui_input.history_entry =
  {
    text;
    mode = Tui_input.Normal;
    pasted = [];
    mentions = [];
    files = [];
    raw = None;
  }

let () =
  (* --- stale history index --- *)
  let history = [ entry "oldest"; entry "newest" ] in
  let stale text =
    {
      (Tui_input.of_text ~history text) with
      Tui_input.history_index = -3;
    }
  in
  (* empty prompt: down steps back to the oldest entry *)
  (match Tui_input.history_move (stale "") 1 with
   | Some (moved, state) ->
       check "stale empty recovers oldest" (moved.text = "oldest");
       check "stale empty index in range" (state.history_index = -2)
   | None -> check "stale empty recovers oldest" false);
  (* non-empty prompt: entries.at(-3) is undefined, refused *)
  check "stale non-empty refused"
    (Tui_input.history_move (stale "edited") 1 = None);
  (* up from stale stays out of range *)
  check "stale up refused" (Tui_input.history_move (stale "") (-1) = None);
  (* in-range behaviour unchanged *)
  let at_newest =
    {
      (Tui_input.of_text ~history "newest") with
      Tui_input.history_index = -1;
    }
  in
  (match Tui_input.history_move at_newest (-1) with
   | Some (moved, _) -> check "in-range up" (moved.text = "oldest")
   | None -> check "in-range up" false);
  check "edited entry refused"
    (Tui_input.history_move
       { at_newest with Tui_input.text = "newest!" }
       (-1)
     = None);

  (* --- directoryRecentValue relative sides --- *)
  check "relative home and directory"
    (Tui_input.directory_recent_value ~home:"." "src" = "~/src");
  check "relative directory under relative home"
    (Tui_input.directory_recent_value ~home:"a/b" "a/b/src" = "~/src");
  check "empty home does not swallow absolute"
    (Tui_input.directory_recent_value ~home:"" "/src" = "/src");
  check "absolute behaviour unchanged"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u/src"
     = "~/src");
  check "outside stays as stored"
    (Tui_input.directory_recent_value ~home:"/home/u" "/etc" = "/etc");

  (* --- expandDirectory separator --- *)
  let expand mode value =
    let text =
      match mode with Tui_input.Directory -> "/cd x" | _ -> "@x"
    in
    let base = Tui_input.of_text text in
    let opt =
      Tui_input.completion_option ~kind:Tui_input.OFile
        ~is_directory:true ~display:value value
    in
    let ac : Tui_input.autocomplete =
      {
        mode;
        index = (match mode with Tui_input.Directory -> 4 | _ -> 0);
        query = "x";
        options = [ opt ];
        selected = 0;
        failed = false;
        confirming = None;
      }
    in
    let state, _ =
      Tui_input.autocomplete_complete
        { base with autocomplete = Some ac }
    in
    state.text
  in
  let sep = String.make 1 Platform.path_sep in
  check "directory expand appends path.sep"
    (expand Tui_input.Directory "~/src" = "/cd ~/src" ^ sep);
  check "directory expand keeps trailing path.sep"
    (expand Tui_input.Directory ("~/src" ^ sep) = "/cd ~/src" ^ sep);
  check "reference expand appends slash"
    (expand Tui_input.Reference "src" = "@src/");

  print_endline "par434 ok"
