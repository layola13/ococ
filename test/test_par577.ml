(* par577: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,limit,mcp,todo}.tsx,
   routes/session/sidebar.tsx, util/{diff,form,todo}.ts,
   feature-plugins/system/diff-viewer-file-tree-utils.ts,
   mini/{form,variant}.shared.ts).

   Gap fixed: mini resolveVariant fitVariant tests the
   normalized session/saved variant for truthiness, so an empty
   string never fits and resolution falls through to the saved
   value (or nothing); ococ returned Some "" whenever no
   variants were offered or "" was among them.  A CLI input
   still passes through normalizeModelVariant alone, so an
   explicit empty input stays Some "" (pinned by par517).
   The rest pins edge semantics probed in this lane that
   earlier lines did not pin. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par577: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

(* --- mini variant resolve: empty session/saved never fits
       (variant.shared.ts fitVariant) --- *)

let () =
  let resolve = Mini_service.resolve_variant in
  check "variant empty session falls to saved"
    (resolve ~input:None ~session:(Some "") ~saved:(Some "max")
       ~variants:[] = Some "max");
  check "variant empty session and saved is none"
    (resolve ~input:None ~session:(Some "") ~saved:(Some "")
       ~variants:[] = None);
  check "variant empty not fitted even when offered"
    (resolve ~input:None ~session:(Some "") ~saved:None
       ~variants:[ ""; "high" ] = None);
  check "variant empty saved alone is none"
    (resolve ~input:None ~session:None ~saved:(Some "")
       ~variants:[ "high" ] = None)

(* --- sidebar mcp/todo collapse asymmetry: the MCP summary
       shows whenever the section is closed, even with two or
       fewer servers whose rows still paint (mcp.tsx Show
       when={!view.open} + list<=2||open), while the Todo
       summary needs more than two items (todo.tsx) --- *)

let () =
  let open Tui_sidebar in
  let server name status = { name; status } in
  let lines =
    mcp_section ~width:42
      (create_sidebar ~color_enabled:false ~mcp_open:false
         ~mcp:[ server "a" Connected; server "b" Failed ] ())
  in
  check "mcp two closed summary and rows"
    (any_line "(1 active, 1 error)" lines
     && any_line "Connected" lines && any_line "Error" lines
     && not (any_line "\xe2\x96\xb6" lines));
  let lines =
    mcp_section ~width:42
      (create_sidebar ~color_enabled:false ~mcp_open:false
         ~mcp:
           [
             server "a" Connected;
             server "b" Needs_auth;
             server "c" Failed;
           ]
         ())
  in
  check "mcp many closed summary plural errors rows hidden"
    (any_line "(1 active, 2 errors)" lines
     && not (any_line "Sign in" lines));
  let todo content status = { content; status } in
  let lines =
    todo_section ~width:42
      (create_sidebar ~color_enabled:false ~todo_open:false
         ~todos:[ todo "one" Pending; todo "two" Completed ] ())
  in
  check "todo two closed no summary rows shown"
    (not (any_line "remaining" lines)
     && any_line "one" lines && any_line "two" lines);
  let lines =
    todo_section ~width:42
      (create_sidebar ~color_enabled:false ~todo_open:false
         ~todos:
           [
             todo "one" Pending;
             todo "two" In_progress;
             todo "three" Cancelled;
           ]
         ())
  in
  check "todo many closed remaining counts pending and progress"
    (any_line "(2 remaining)" lines && not (any_line "one" lines))

(* --- util/diff.ts: splitAddedPatch rejects a zero count (the
       body still splits to one empty line) and a marker-only
       body; splitPatchHunks leaves a lone hunk headerless and
       counts a junk line as a context row in splitRows --- *)

let () =
  check "split added zero count rejected"
    (Tui_util.split_added_patch "@@ -0,0 +1,0 @@\n" 10 = None);
  check "split added marker only rejected"
    (Tui_util.split_added_patch
       "@@ -0,0 +1,1 @@\n\\ No newline at end of file" 10
     = None);
  (match
     Tui_util.split_added_patch "--- a/f\n+++ b/f\n@@ -0,0 +1,3 @@\n+a\n+b\n+c" 2
   with
   | Some [ first; second ] ->
       check "split added prefix kept and chunk headers"
         (contains first.Tui_util.patch "--- a/f\n+++ b/f\n@@ -0,0 +1,2 @@\n+a\n+b"
          && contains second.Tui_util.patch "@@ -0,0 +3,1 @@\n+c"
          && first.Tui_util.rows = 2 && second.Tui_util.rows = 1)
   | _ -> check "split added prefix kept and chunk headers" false);
  (match Tui_util.split_patch_hunks "@@ -1 +1 @@\n-a\n+b\n" with
   | [ only ] ->
       check "split hunks lone hunk headerless"
         (only.Tui_util.hunk_header = None
          && only.Tui_util.hunk_rows = None)
   | _ -> check "split hunks lone hunk headerless" false);
  check "split rows junk line is a row"
    (Tui_util.split_hunk_rows "@@ -1,2 +1,2 @@\njunk\n ctx\n" = 2);
  check "split rows run takes max side"
    (Tui_util.split_hunk_rows "@@ -1,3 +1,1 @@\n-a\n-b\n-c\n+x\n" = 3)

(* --- diff-viewer-file-tree-utils.ts: duplicate files keep
       both rows in id order, a dot segment is a real
       directory, flatten checks the chain head (not the
       collapsed tail) against the expanded set, and moving
       from an unknown current ignores the offset sign --- *)

let () =
  let file name =
    { Tui_feature.file = name; patch = ""; additions = 0; deletions = 0;
      status = "modified" }
  in
  let tree =
    Tui_feature.build_file_tree [ file "a/x.txt"; file "a/x.txt" ]
  in
  let rows = Tui_feature.flatten_file_tree tree in
  check "file tree duplicate files both rows"
    (List.filter_map (fun r -> r.Tui_feature.row_file_index) rows
     = [ 0; 1 ]);
  let tree = Tui_feature.build_file_tree [ file "./x.txt" ] in
  let rows = Tui_feature.flatten_file_tree tree in
  check "file tree dot segment kept"
    (List.map (fun r -> r.Tui_feature.row_name) rows = [ "."; "x.txt" ]);
  let tree =
    Tui_feature.build_file_tree [ file "a/b/c.txt"; file "a/b/d.txt" ]
  in
  (* nodes: 0=a, 1=b, 2=c.txt, 3=d.txt; expanding only the
     collapsed tail b does not open the a/b row *)
  let rows = Tui_feature.flatten_file_tree ~expanded:[ 1 ] tree in
  check "file tree expanded checks chain head"
    (List.map (fun r -> r.Tui_feature.row_name) rows = [ "a/b" ]);
  let rows = Tui_feature.flatten_file_tree ~expanded:[ 0 ] tree in
  check "file tree expanded head opens chain"
    (List.map (fun r -> r.Tui_feature.row_name) rows
     = [ "a/b"; "c.txt"; "d.txt" ]);
  check "move patch unknown current ignores offset"
    (Tui_feature.move_patch_file_index [ 3; 5 ] (Some 9) (-1) = Some 3);
  check "move patch clamps at both ends"
    (Tui_feature.move_patch_file_index [ 3; 5 ] (Some 5) 7 = Some 5
     && Tui_feature.move_patch_file_index [ 3; 5 ] (Some 3) (-7)
        = Some 3)

(* --- util/form.ts + mini form.shared.ts: an empty options
       array is truthy (not textual, custom row still offered,
       every answer rejected), formSelected falls back to the
       custom row only for strings, and initial values keep a
       repeated key at its first position with the last value
       (Object.fromEntries) --- *)

let () =
  let open Mini_service in
  let option value : form_option =
    { value; label = value; description = None }
  in
  let empty_options =
    form_field ~key:"pick" ~options:[] ~custom:true F_string
  in
  check "form empty options not textual"
    (not (form_textual (Some empty_options)));
  check "form empty options custom offered"
    (form_custom (Some empty_options)
     && form_rows (Some empty_options) = []);
  check "form empty options selected is custom row"
    (form_selected (Some empty_options) (Some (Str "anything")) = 0);
  check "form empty options answer rejected without custom"
    (form_validate_value
       (form_field ~key:"pick" ~options:[] F_string)
       (Some (Str "anything"))
     = Some "Select an available option");
  let boolean = form_field ~key:"ok" F_boolean in
  check "form selected boolean rows"
    (form_selected (Some boolean) (Some (Bool false)) = 1
     && form_selected (Some boolean) (Some (Str "Yes")) = 0);
  let form =
    {
      id = "form_par577";
      session_id = "ses_par577";
      fields =
        [
          form_field ~key:"name" ~default:(Str "first") F_string;
          form_field ~key:"other" ~default:(Str "x") F_string;
          form_field ~key:"name" ~default:(Str "last") F_string;
          form_field ~key:"choice" ~custom:true
            ~options:[ option "a"; option "b" ]
            ~default:(Str "a") F_string;
          form_field ~key:"free" ~custom:true
            ~options:[ option "a" ] ~default:(Str "mine") F_string;
        ];
    }
  in
  let state = form_create form in
  check "form initial repeated key first position last value"
    (state.answers
     = [
         ("name", Str "last");
         ("other", Str "x");
         ("choice", Str "a");
         ("free", Str "mine");
       ]);
  check "form initial custom only for off-list default"
    (state.custom_text = [ ("free", "mine") ]);
  check "form label empty title kept"
    (form_label (form_field ~key:"k" ~title:"" F_string) = "");
  check "form placeholder empty kept"
    (form_placeholder
       (Some (form_field ~key:"k" ~placeholder:"" F_string))
     = "")
