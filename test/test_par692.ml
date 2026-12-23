(* par692: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   packages/tui/src/routes/session/{index,group-view,
   message-parts,rows}.tsx/.ts, grouping/session.ts).

   Gap fixed: group-view.tsx InstructionsGroup mounts its
   Children (mode "normal") under the header when expanded --
   <Show when={disclosure.expanded()}><Children .../></Show>
   -- and the header itself has no count guard. par688 had
   removed the expanded children as "header only", losing
   the synthetic instruction rows (content loss on expand,
   and at high verbosity where index.tsx groupExpanded opens
   instructions by default). The header/children have no
   gap or margin between them, unlike ActivityGroup's
   gap-1/marginTop-1 expanded box. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par692: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let render ?verbosity ?expanded_groups messages =
  Tui_message.render_messages ~color:false ~width:80 ?verbosity
    ?expanded_groups messages

let instruction paths description =
  Message.synthetic
    ~metadata:
      [
        ( "instruction",
          Message.Object
            [
              ( "paths",
                Message.Array
                  (List.map (fun p -> Message.String p) paths) );
            ] );
      ]
    ~description "loaded692"

(* --- Medium: collapsed hides the child row, expanded shows
   it directly under the header (no blank row between). --- *)
let () =
  let msg = instruction [ "/proj/AGENTS.md" ] "Instructions loaded 692" in
  let collapsed = render ~verbosity:Tui_message.Medium [ msg ] in
  check "medium collapsed hides child"
    (contains (String.concat "\n" collapsed) "Instructions: 1 file"
    && not (contains (String.concat "\n" collapsed) "Instructions loaded 692"));
  let expanded =
    render ~verbosity:Tui_message.Medium
      ~expanded_groups:[ "instructions:" ^ Message.id msg ]
      [ msg ]
  in
  let text = String.concat "\n" expanded in
  check "medium expanded shows child"
    (contains text "Instructions: 1 file"
    && contains text "Instructions loaded 692");
  let header_at =
    let rec go i = function
      | [] -> -1
      | line :: rest ->
          if contains line "Instructions: 1 file" then i else go (i + 1) rest
    in
    go 0 expanded
  in
  check "expanded child directly under header"
    (header_at >= 0
    && header_at + 1 < List.length expanded
    && contains (List.nth expanded (header_at + 1)) "Instructions loaded 692")

(* --- High: index.tsx groupExpanded opens instructions by
   default, so the child row shows with no toggle; toggling
   the key collapses it again. --- *)
let () =
  let msg = instruction [ "/proj/AGENTS.md" ] "High default 692" in
  let opened = render ~verbosity:Tui_message.High [ msg ] |> String.concat "\n" in
  check "high opens instructions by default"
    (contains opened "Instructions: 1 file" && contains opened "High default 692");
  let closed =
    render ~verbosity:Tui_message.High
      ~expanded_groups:[ "instructions:" ^ Message.id msg ]
      [ msg ]
    |> String.concat "\n"
  in
  check "high toggle collapses instructions"
    (contains closed "Instructions: 1 file"
    && not (contains closed "High default 692"))

(* --- Two loads in one group: distinct-path count across
   both, expanded children in message order. --- *)
let () =
  let first = instruction [ "/a.md"; "/shared.md" ] "First load 692" in
  let second = instruction [ "/shared.md"; "/b.md" ] "Second load 692" in
  let expanded =
    render ~verbosity:Tui_message.Medium
      ~expanded_groups:[ "instructions:" ^ Message.id first ]
      [ first; second ]
    |> String.concat "\n"
  in
  check "group distinct count" (contains expanded "Instructions: 3 files");
  let index_of needle =
    let h = String.length expanded and n = String.length needle in
    let rec go i =
      if i + n > h then -1
      else if String.sub expanded i n = needle then i
      else go (i + 1)
    in
    go 0
  in
  check "expanded children in order"
    (index_of "First load 692" >= 0
    && index_of "First load 692" < index_of "Second load 692")

(* --- Low: instructions nest inside the activity group.
   Expanding activity alone reveals only the instructions
   header; expanding instructions too reveals the child. --- *)
let () =
  let msg = instruction [ "/proj/AGENTS.md" ] "Nested load 692" in
  let activity_key =
    match Tui_message.group_summary_rows ~color:false ~width:80 [ msg ] with
    | (key, _) :: _ -> key
    | [] -> failwith "par692: low activity summary row"
  in
  let instructions_key = "instructions:" ^ Message.id msg in
  let activity_only =
    render ~verbosity:Tui_message.Low ~expanded_groups:[ activity_key ] [ msg ]
    |> String.concat "\n"
  in
  check "low activity expanded shows header only"
    (contains activity_only "Instructions: 1 file"
    && not (contains activity_only "Nested load 692"));
  let both =
    render ~verbosity:Tui_message.Low
      ~expanded_groups:[ activity_key; instructions_key ]
      [ msg ]
    |> String.concat "\n"
  in
  check "low both expanded shows child"
    (contains both "Instructions: 1 file" && contains both "Nested load 692")
