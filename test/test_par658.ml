(* par658: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/prompt/directory-completion.ts
   directoryAutocompleteSearch/directorySearch, and
   packages/tui/test/prompt/autocomplete.test.ts).

   Gap fixed: the parent-chain test in Tui_input.directory_search
   accepted a trailing slash, so "/cd ../" (and "../../") took
   the /^(?:\.\.\/)*\.\.$/ branch and completed subdirectories
   with a prefix one level too deep ("../../sibling/").  The
   original regex requires the chain to end in ".."; "../"
   falls through to directorySearch, whose prefix is the typed
   parent itself ("../sibling/").  Chains ending in ".." keep
   the explicit-root branch exactly as before. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par658: " ^ name)

(* --- directory-completion.ts directoryAutocompleteSearch --- *)

let () =
  let search = Tui_input.directory_search ~root:"/proj/app" ~home:"/home/u" in
  (* the gap: a trailing slash after the chain is an ordinary
     parent search, prefix = the typed parent *)
  check "dotdot slash prefix" (search "../" = ("/proj/app/../", "../", ""));
  check "dotdot dotdot slash prefix"
    (search "../../" = ("/proj/app/../../", "../../", ""));
  (* chains ending in ".." keep the explicit-root branch:
     prefix is the query plus one slash *)
  check "dotdot chain" (search ".." = ("/proj/app/..", "../", ""));
  check "dotdot dotdot chain"
    (search "../.." = ("/proj/app/../..", "../../", ""));
  check "triple dotdot chain"
    (search "../../.." = ("/proj/app/../../..", "../../../", ""));
  (* neighbouring shapes unchanged *)
  check "dotdot leaf" (search "../si" = ("/proj/app/../", "../", "si"));
  check "dotdot slash leaf"
    (search "../sibling/co" = ("/proj/app/../sibling/", "../sibling/", "co"));
  check "single dot slash" (search "./" = ("/proj/app/./", "./", ""));
  check "empty query" (search "" = ("/proj/app", "", ""))

(* --- /cd completion end to end (autocomplete.tsx directory mode) --- *)

let mkdir path =
  try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()

let () =
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par658-%d" (Unix.getpid ()))
  in
  mkdir tmp;
  mkdir (Filename.concat tmp "proj");
  mkdir (Filename.concat tmp "sibling");
  mkdir (Filename.concat tmp "proj/nested");
  let candidates =
    {
      Tui_input.no_candidates with
      directory_root = Filename.concat tmp "proj";
    }
  in
  let values_of text =
    let state =
      Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
    in
    match state.Tui_input.autocomplete with
    | Some ac ->
        List.map
          (fun (o : Tui_input.completion_option) -> o.value)
          ac.Tui_input.options
    | None -> failwith ("par658: no autocomplete for " ^ text)
  in
  (* the gap, user-visible: children of the parent complete
     under "../", not "../../" *)
  check "cd dotdot slash options"
    (values_of "/cd ../" = [ "../"; "../proj/"; "../sibling/" ]);
  (* the chain without the trailing slash: exact ".." first,
     then the same children *)
  check "cd dotdot options"
    (values_of "/cd .." = [ ".."; "../proj/"; "../sibling/" ]);
  (* selecting a child of "../" inserts the typed parent once *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cd ../si") candidates
  in
  let state, _ =
    Tui_input.step_with_candidates state candidates Tui_input.Enter
  in
  check "cd dotdot slash select" (state.Tui_input.text = "/cd ../sibling/")
