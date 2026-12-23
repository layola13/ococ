(* par670: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/component/prompt/autocomplete.tsx
   fileSearchKey, prompt/reference-completion.ts
   mentionSearchBase, prompt/parse.ts parseFileLineRange,
   prompt/directory-completion.ts directoryAutocomplete).

   Gap fixed: the /cd directory completion searched the raw
   argument, so "/cd foo#12" matched directory names against
   "foo#12" and offered nothing.  fileSearchKey computes
   mentionSearchBase(search()) before branching on the mode, so
   the directory search -- and the recents callback, which reads
   the resolved query -- sheds a complete #start(-end)? suffix
   and a bare trailing # exactly as the @ search does, and
   selecting a row replaces the whole argument, suffix included. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par670: " ^ name)

let mkdir path =
  try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()

let () =
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par670-%d" (Unix.getpid ()))
  in
  mkdir tmp;
  mkdir (Filename.concat tmp "proj");
  mkdir (Filename.concat tmp "proj/foo");
  mkdir (Filename.concat tmp "proj/foo/sub");
  mkdir (Filename.concat tmp "proj/foobar");
  mkdir (Filename.concat tmp "proj/bar");
  let candidates =
    {
      Tui_input.no_candidates with
      directory_root = Filename.concat tmp "proj";
      directory_recents = [ Filename.concat tmp "proj/bar" ];
    }
  in
  let autocomplete_of text =
    let state =
      Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
    in
    match state.Tui_input.autocomplete with
    | Some ac -> ac
    | None -> failwith ("par670: no autocomplete for " ^ text)
  in
  let values_of text =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (autocomplete_of text).Tui_input.options
  in
  (* the gap: a #line-range suffix sheds before the directory
     search, in every shape mentionSearchBase sheds it *)
  check "cd hash line" (values_of "/cd foo#12" = [ "foo/"; "foobar/" ]);
  check "cd hash range" (values_of "/cd foo#1-2" = [ "foo/"; "foobar/" ]);
  check "cd hash open range" (values_of "/cd foo#3-" = [ "foo/"; "foobar/" ]);
  check "cd bare trailing hash" (values_of "/cd foo#" = [ "foo/"; "foobar/" ]);
  (* a suffix that is not a line range stays in the leaf *)
  check "cd hash word stays" (values_of "/cd foo#x" = []);
  check "cd hash at start stays" (values_of "/cd #12" = []);
  check "cd lone hash stays" (values_of "/cd #" = []);
  (* the shed query also drives the exact row and the child
     listing: "/cd foo/#12" searches "foo/", not a "#12" leaf
     inside foo, and the search does not read as failed *)
  check "cd hash after slash"
    (values_of "/cd foo/#12" = [ "foo/"; "foo/sub/" ]);
  check "cd hash after slash not failed"
    (not (autocomplete_of "/cd foo/#12").Tui_input.failed);
  (* selecting a row replaces the whole argument, suffix included
     (insertDirectory over the argument range) *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cd fo#9") candidates
  in
  let state, _ =
    Tui_input.step_with_candidates state candidates Tui_input.Enter
  in
  check "cd hash select" (state.Tui_input.text = "/cd foo/");
  (* the recents callback reads the resolved (shed) query: only
     an empty one prepends recents, so a shed-to-nonempty query
     keeps them out and the empty argument still shows them *)
  check "cd hash no recents" (values_of "/cd #1" = []);
  check "cd empty recents first"
    (match values_of "/cd " with
     | first :: _ -> Filename.basename first = "bar"
     | [] -> false)
