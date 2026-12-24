(* par701: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched: TS
   context/session-tabs-model.ts sessionTabDetail,
   feature-plugins/system/diff-viewer.tsx (card view is
   status === "modified" ? view() : "unified", sources /
   initialMode) + diff-viewer-file-tree-utils.ts
   buildFileTree/flattenFileTree, mini/footer.command.tsx
   RunModelSelectBody, util/form.ts formValidateValue,
   feature-plugins/sidebar/context.tsx + util/session.ts
   contextUsage; cli-rs plugins/diffs/{sources,viewer}.rs).

   No provable new 1:1 gap fixed in this pass: the card-view
   status gate and the settled TS/cli-rs readings from par697
   all check out.  One candidate left for the integrator:
   config diffs.source / persisted memory.source initial
   mode (diff-viewer.tsx initialMode) has no ococ wiring --
   screens diff_source starts at "branch" (tui_data.ml) and
   turn-mode initial files would need the session-diff load,
   so it is not a one-line pin.  These probes pin edges no
   earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par701: " ^ name)

module S = Mini_service
module F = Tui_feature

let () =
  (* --- sidebar tab detail (session-tabs-model.ts
     sessionTabDetail): branch shows only for a worktree off
     the default branch; an empty project falls through to
     the branch alone (branch ?? project), a non-worktree or
     current === default (both absent included) shows the
     project alone --- *)
  check "tab detail empty project branch"
    (Tui_sidebar.tab_detail ~project:"" ~current:(Some "feat")
       ~default_branch:(Some "main") ~worktree:true
     = "feat");
  check "tab detail non-worktree project"
    (Tui_sidebar.tab_detail ~project:"proj" ~current:(Some "feat")
       ~default_branch:(Some "main") ~worktree:false
     = "proj");
  check "tab detail no branches project"
    (Tui_sidebar.tab_detail ~project:"proj" ~current:None
       ~default_branch:None ~worktree:true
     = "proj")

let diff_file file : F.diff_file =
  { file; patch = ""; additions = 0; deletions = 0; status = "modified" }

let () =
  (* --- diff file tree (diff-viewer-file-tree-utils.ts
     buildFileTree): empty segments are filtered, a file
     with no segments is skipped entirely, and later files
     keep their original fileIndex --- *)
  let tree =
    F.build_file_tree [ diff_file ""; diff_file "a//b.txt"; diff_file "c.txt" ]
  in
  let rows = F.flatten_file_tree tree in
  check "tree empty and double slash rows"
    (List.map (fun (row : F.tree_row) -> (row.row_name, row.row_file_index)) rows
     = [ ("a", None); ("b.txt", Some 1); ("c.txt", Some 2) ])

let model id name ?(cost_input = None) ?(status = "active") () : S.catalog_model =
  { id; name; cost_input; status; variants = [] }

let provider id name models : S.catalog_provider = { id; name; models }

let () =
  (* --- mini model menu footers (footer.command.tsx
     RunModelSelectBody): Free is opencode-provider
     zero-cost only, so a zero-cost model elsewhere falls
     back to the model-id footer (or none when name = id);
     current beats Free; a deprecated current model is
     dropped like any deprecated model --- *)
  let items =
    S.model_menu ~current:None
      [
        provider "acme" "Acme"
          [
            model "same" "same" ~cost_input:(Some 0.) ();
            model "diff" "Different" ~cost_input:(Some 0.) ();
          ];
      ]
  in
  check "model menu non-opencode zero cost no footer"
    ((List.nth items 0).footer = Some "diff"
    && (List.nth items 1).footer = None);
  let current =
    Some (Model_ref.make ~provider_id:"opencode" ~model_id:"free" ())
  in
  let items =
    S.model_menu ~current
      [
        provider "opencode" "OpenCode"
          [ model "free" "Free Model" ~cost_input:(Some 0.) () ];
      ]
  in
  check "model menu current beats free"
    ((List.hd items).footer = Some "current"
    && (List.hd items).footer_tone = Some S.Tone_selection
    && (List.hd items).current);
  let items =
    S.model_menu ~current
      [
        provider "opencode" "OpenCode"
          [
            model "free" "Free Model" ~cost_input:(Some 0.)
              ~status:"deprecated" ();
          ];
      ]
  in
  check "model menu deprecated current dropped" (items = [])

let () =
  (* --- form validation (util/form.ts formValidateValue):
     maxItems is reported before option membership, the
     number bound reads in JS number text, an empty option
     list still rejects a non-custom string answer, and a
     custom multiselect may carry values outside its
     options --- *)
  let multi =
    S.form_field ~key:"m" ~max_items:1
      ~options:[ { S.value = "a"; label = "A"; description = None } ]
      S.F_multiselect
  in
  check "form validate max items before options"
    (S.form_validate_value multi (Some (S.Str_list [ "a"; "zzz" ]))
     = Some "Select at most 1");
  let custom_multi =
    S.form_field ~key:"m" ~custom:true
      ~options:[ { S.value = "a"; label = "A"; description = None } ]
      S.F_multiselect
  in
  check "form validate custom multi outside options"
    (S.form_validate_value custom_multi (Some (S.Str_list [ "mine" ]))
     = None);
  let number = S.form_field ~key:"n" ~minimum:1e21 S.F_number in
  check "form validate minimum exponent text"
    (S.form_validate_value number (Some (S.Num 5.))
     = Some "Must be at least 1e+21");
  let string = S.form_field ~key:"s" ~options:[] S.F_string in
  check "form validate empty options reject"
    (S.form_validate_value string (Some (S.Str "x"))
     = Some "Select an available option")

let () = print_endline "par701 ok"
