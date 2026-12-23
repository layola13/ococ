(* par601: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   mini/footer.form.tsx + mini/form.shared.ts, routes/session/
   form.tsx, and the cli-rs mini footers/mod.rs form_key twin).

   Gap fixed: in the mini form, Tab / Shift-Tab while a textual
   field or the custom-answer edit is open delegated to the
   session form's submitInput, committing the draft and moving
   to the next/previous field.  Mini's keyboard handler returns
   while editing (footer.form.tsx: escape and pgup/pgdn run,
   then [if (state().editing) return]; the textarea's onSubmit
   is Enter only), and cli-rs form_key likewise handles only
   "return" while editing -- Tab never commits or moves there.
   The session form keeps its tab-commit (form.tsx editing
   layer), pinned below as the contrast. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par601: " ^ name)

let mini_state view =
  let session = Session.create "ses_par601" in
  let state = Mini_live.create session in
  { state with Mini_live.form_view = Some view }

let view_of state =
  match state.Mini_live.form_view with
  | Some view -> view
  | None -> failwith "par601: form submitted unexpectedly"

let textual_fields =
  [
    Form_present.make_field ~key:"name" ~title:"Name" "string";
    Form_present.make_field ~key:"note" ~title:"Note" "string";
  ]

(* --- textual field: Tab / Shift-Tab neither commit nor move --- *)

let () =
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields:textual_fields) with
      text = "hello";
    }
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  let after = view_of state in
  check "mini textual tab stays"
    (after.tab = 0 && after.text = "hello" && after.error = ""
     && Form_present.answer_of after "name" = None);
  let state, _ =
    Mini_live.step_form_view (mini_state view)
      Mini.Shift_tab
  in
  let after = view_of state in
  check "mini textual shift-tab stays"
    (after.tab = 0 && after.text = "hello"
     && Form_present.answer_of after "name" = None);
  (* a required textual field left empty: Tab raises no error
     and Shift-Tab does not leave backwards either *)
  let fields =
    [
      Form_present.make_field ~key:"name" ~title:"Name" "string";
      Form_present.make_field ~key:"note" ~title:"Note" ~required:true
        "string";
    ]
  in
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields) with
      tab = 1;
      text = "";
    }
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  let after = view_of state in
  check "mini required textual tab no error"
    (after.tab = 1 && after.error = "");
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Shift_tab
  in
  let after = view_of state in
  check "mini required textual shift-tab stays"
    (after.tab = 1 && after.error = "")

(* --- custom-answer edit: Tab / Shift-Tab keep the edit open --- *)

let () =
  let fields =
    [
      Form_present.make_field ~key:"pick" ~title:"Pick" ~custom:true
        ~options:[ ("a", "A", None); ("b", "B", None) ]
        "string";
      Form_present.make_field ~key:"note" ~title:"Note" "string";
    ]
  in
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields) with
      selected = 2;
      editing = true;
      text = "mine";
    }
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  let after = view_of state in
  check "mini custom tab keeps edit"
    (after.tab = 0 && after.editing && after.text = "mine"
     && Form_present.answer_of after "pick" = None);
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Shift_tab
  in
  let after = view_of state in
  check "mini custom shift-tab keeps edit"
    (after.tab = 0 && after.editing && after.text = "mine")

(* --- contrasts: Enter still commits, choice/review Tab moves,
       and the session form still tab-commits --- *)

let () =
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields:textual_fields) with
      text = "hello";
    }
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Enter
  in
  let after = view_of state in
  check "mini textual enter commits and advances"
    (after.tab = 1
     && Form_present.answer_of after "name" = Some (Json.String "hello"));
  (* choice field, not editing: Tab validates then moves *)
  let fields =
    [
      Form_present.make_field ~key:"ok" ~title:"OK" ~required:true
        "boolean";
      Form_present.make_field ~key:"note" ~title:"Note" "string";
    ]
  in
  let view = Form_present.create_view ~title:"Ask" ~fields in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  let after = view_of state in
  check "mini choice tab validates and stays"
    (after.tab = 0 && after.error = "Answer required");
  let view =
    Form_present.set_answer view "ok" (Json.Bool true)
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  check "mini choice tab moves when valid" ((view_of state).tab = 1);
  (* review tab: Tab wraps to the first field *)
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields:textual_fields) with
      tab = 2;
    }
  in
  let state, _ =
    Mini_live.step_form_view (mini_state view) Mini.Tab
  in
  check "mini review tab wraps" ((view_of state).tab = 0);
  (* session form: Tab on a textual field commits and moves
     (form.tsx editing layer), unchanged *)
  let view =
    {
      (Form_present.create_view ~title:"Ask" ~fields:textual_fields) with
      text = "hello";
    }
  in
  let after, outcome = Form_present.step_view view Form_present.Tab_key in
  check "session textual tab commits and moves"
    (outcome = None && after.tab = 1
     && Form_present.answer_of after "name" = Some (Json.String "hello"))
