(* par644: transcript agent colors vs opencode v2.6.6 (source
   read as text only, never compiled or run:
   packages/tui/src/context/local.tsx agent.color,
   routes/session/index.tsx AssistantFooter + UserMessage).

   Gap fixed: local.tsx agent.color(id) resolves the visible
   agent's config color override, else the categorical colors at
   step 400 (new designs) or 200 deduplicated by value, by
   visible-agent index, with an unknown id taking colors[0].
   AssistantFooter colors the agent name by the message's own
   agent; UserMessage's left border by the session's agent
   (session.agent ?? "build"), or border.base while the prompt
   is pending delivery.  The replica's transcript never received
   the visible-agent list at all: footer and border always took
   categorical[0] at step 400, so a plan/custom-colored agent's
   footer and a plan session's user border rendered in build's
   color, and turning new designs off never moved either to the
   step-200 tint.  The resolved color is also a render-cache
   external input of the chunk (like the catalog model name):
   a history first rendered before the agent list landed must
   recolor when it arrives, not keep colors[0] forever. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par644: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let fg c =
  Printf.sprintf "38;2;%d;%d;%d" c.Tui_theme.r c.Tui_theme.g c.Tui_theme.b

let theme = Tui_theme.default

(* deduplicated categorical colors at a step, as local.tsx *)
let colors_at step =
  List.fold_left
    (fun acc scale ->
      let color = Tui_theme.hue_get scale step in
      if List.mem color acc then acc else acc @ [ color ])
    [] theme.Tui_theme.categorical

let agents =
  [ ("build", None); ("plan", None); ("custom644", Some "#12ab34") ]

let model : Message.model_ref =
  { providerID = "prov644"; id = "mod644"; variant = None }

let assistant_msg id agent =
  Message.assistant ~id ~agent ~model ~finish:"stop"
    ~time_created:1_700_000_000_000L
    ~time_completed:1_700_000_001_000L
    [ Message.Text { text = "answer " ^ id; native = None } ]

let render ?(agent_colors = agents) ?(session_agent = "build")
    ?(new_designs = true) messages =
  Tui_message.render_messages ~color:true ~theme ~agent_colors
    ~session_agent ~new_designs ~width:80 messages
  |> String.concat "\n"

let () =
  let c400 = colors_at 400 and c200 = colors_at 200 in
  check "palette has distinct steps"
    (List.length c400 >= 3 && List.nth c400 1 <> List.nth c200 1);
  (* footer: the message's own agent, by visible index *)
  let plan = render [ assistant_msg "msg644_plan" "plan" ] in
  check "plan footer takes categorical[1]@400"
    (contains plan (fg (List.nth c400 1)));
  check "plan footer is not build's color"
    (not (contains plan (fg (List.nth c400 0) ^ "mPlan")));
  let build = render [ assistant_msg "msg644_build" "build" ] in
  check "build footer takes categorical[0]@400"
    (contains build (fg (List.nth c400 0)));
  (* config color override wins over the index color *)
  let custom = render [ assistant_msg "msg644_custom" "custom644" ] in
  check "custom agent footer takes its hex override"
    (contains custom (fg (Tui_theme.of_hex "#12ab34")));
  (* unknown agent id -> colors[0] *)
  let unknown = render [ assistant_msg "msg644_unknown" "ghost644" ] in
  check "unknown agent footer takes colors[0]"
    (contains unknown (fg (List.nth c400 0)));
  (* no agent list loaded yet -> colors[0] *)
  let unloaded =
    render ~agent_colors:[] [ assistant_msg "msg644_unloaded" "plan" ]
  in
  check "unloaded agent list footer takes colors[0]"
    (contains unloaded (fg (List.nth c400 0)));
  (* new designs off -> step 200 *)
  let old =
    render ~new_designs:false [ assistant_msg "msg644_old" "plan" ]
  in
  check "old-designs plan footer takes categorical[1]@200"
    (contains old (fg (List.nth c200 1)));
  (* user border: the session's agent, not the composer's *)
  let user = Message.user ~id:"msg644_user" "hello par644" in
  let plan_session = render ~session_agent:"plan" [ user ] in
  check "plan session user border takes categorical[1]@400"
    (contains plan_session (fg (List.nth c400 1)));
  let build_session = render ~session_agent:"build" [ user ] in
  check "build session user border takes categorical[0]@400"
    (contains build_session (fg (List.nth c400 0)));
  (* pending delivery border stays border.base *)
  let pending =
    Tui_message.message_lines ~color:true ~theme ~agent_colors:agents
      ~session_agent:"plan" ~pending:true ~width:80
      (Message.user ~id:"msg644_pending" "queued par644")
    |> String.concat "\n"
  in
  check "pending user border is border.base"
    (contains pending (fg theme.Tui_theme.border_base));
  check "pending user border is not the agent color"
    (not (contains pending (fg (List.nth c400 1))));
  (* dedupe by value: a repeated scale does not shift later
     agents (local.tsx dedupeWith on equals) *)
  let s0 = List.nth theme.Tui_theme.categorical 0 in
  let s1 = List.nth theme.Tui_theme.categorical 1 in
  let dup_theme = { theme with Tui_theme.categorical = [ s0; s0; s1 ] } in
  (* deduped palette has 2 colors, so index 2 wraps to colors[0]
     (local.tsx colors()[index % colors().length]); without the
     dedupe it would land on the third scale directly *)
  check "duplicate scale deduped before indexing"
    (Tui_message.agent_color_of dup_theme ~new_designs:true
       ~agent_colors:[ ("a", None); ("b", None); ("c", None) ] "c"
     = Tui_theme.hue_get s0 400);
  check "second agent takes the second deduped color"
    (Tui_message.agent_color_of dup_theme ~new_designs:true
       ~agent_colors:[ ("a", None); ("b", None); ("c", None) ] "b"
     = Tui_theme.hue_get s1 400);
  (* render cache: the same history recolors when the agent list
     lands, and when the session agent switches *)
  let history =
    [
      Message.user ~id:"msg644_cache_user" "cache hello";
      assistant_msg "msg644_cache_plan" "plan";
    ]
  in
  let before = render ~agent_colors:[] ~session_agent:"build" history in
  check "cache warm-up renders colors[0]"
    (contains before (fg (List.nth c400 0)));
  let after = render ~session_agent:"plan" history in
  check "agent list landing recolors the cached footer/border"
    (contains after (fg (List.nth c400 1)));
  let back = render ~session_agent:"build" history in
  check "session agent switch back recolors the user border"
    (contains back (fg (List.nth c400 0)));
  print_endline "par644 ok"
