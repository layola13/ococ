(* Slash completion prefix families (user 2026-12-26): typing
   /cxu showed only part of the family (cxu-savmtool-config
   missing) and /cxu-relay showed only pi, because the original
   fuzzysort limit 10 + take 10 truncated same-prefix plugin
   commands. Command prefix matches must all list, first, and
   scroll in the popup; non-prefix fuzzy matches fill up to 10;
   reference completion keeps the original cap. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("cxu-menu-limit: " ^ name)

let command ?description name =
  Tui_input.completion_option ~kind:Tui_input.OCommand ?description
    ~display:("/" ^ name) name

let values options =
  List.map (fun (o : Tui_input.completion_option) -> o.value) options

let relay_ids =
  [
    "codex"; "claude"; "codebuddy"; "agy"; "pi"; "meta"; "grok";
    "mini"; "cline"; "command-code"; "copilot"; "kilo"; "kiro";
    "auggie";
  ]

let cxu_commands =
  List.map command
    ([
       "cxu-access"; "cxu-explorer"; "cxu-git"; "cxu-lang";
       "cxu-logo"; "cxu-replay"; "cxu-save"; "cxu-savmtool";
       "cxu-savmtool-config"; "cxu-splitview"; "cxu-theme";
       "cxu-tips";
     ]
    @ List.map (fun id -> "cxu-relay-" ^ id) relay_ids
    @ [ "cxu-relay-setall"; "cxu-relay-restart" ])

let () =
  (* /cxu: the whole family (12 + 14 relay + setall + restart = 28),
     savmtool-config included, nothing truncated *)
  let options = Tui_input.filter_options Tui_input.Command "cxu" cxu_commands in
  check "cxu family complete" (List.length options = 28);
  check "savmtool-config present"
    (List.mem "cxu-savmtool-config" (values options));
  check "all cxu options are prefix matches"
    (List.for_all
       (fun v -> String.length v >= 3 && String.sub v 0 3 = "cxu")
       (values options));
  (* /cxu-relay: 14 clients + setall + restart, not just pi *)
  let options =
    Tui_input.filter_options Tui_input.Command "cxu-relay" cxu_commands
  in
  check "relay family complete" (List.length options = 16);
  check "relay setall present"
    (List.mem "cxu-relay-setall" (values options));
  check "relay restart present"
    (List.mem "cxu-relay-restart" (values options));
  check "relay pi present" (List.mem "cxu-relay-pi" (values options));
  (* through refresh_autocomplete (the take-10 site): same list *)
  let candidates =
    { Tui_input.no_candidates with commands = cxu_commands }
  in
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cxu") candidates
  in
  (match state.autocomplete with
   | Some ac ->
       check "refresh cxu complete" (List.length ac.options = 28);
       check "refresh savmtool-config present"
         (List.mem "cxu-savmtool-config" (values ac.options))
   | None -> check "refresh cxu open" false);
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cxu-relay")
      candidates
  in
  (match state.autocomplete with
   | Some ac -> check "refresh relay complete" (List.length ac.options = 16)
   | None -> check "refresh relay open" false);
  (* prefix matches rank before a description-only fuzzy match,
     and fuzzy matches only fill up to 10 total *)
  let described =
    command ~description:"cxu" "zzz"
  in
  let options =
    Tui_input.filter_options Tui_input.Command "cxu"
      (described :: cxu_commands)
  in
  check "prefix family excludes fill beyond cap"
    (List.length options = 28
    && not (List.mem "zzz" (values options)));
  let few =
    [ command "cxu-git"; command "cxu-lang" ]
    @ List.init 12 (fun i ->
          command ~description:"cxu" (Printf.sprintf "other%02d" i))
  in
  let options = Tui_input.filter_options Tui_input.Command "cxu" few in
  check "fuzzy fill caps total at 10" (List.length options = 10);
  check "prefix matches first"
    (match values options with
     | first :: second :: _ ->
         (first = "cxu-git" && second = "cxu-lang")
         || (first = "cxu-lang" && second = "cxu-git")
     | _ -> false);
  (* reference mode keeps the original limit 10 *)
  let agents =
    List.init 15 (fun i ->
        Tui_input.completion_option ~kind:Tui_input.OAgent
          ~display:(Printf.sprintf "@agent%02d" i)
          (Printf.sprintf "agent%02d" i))
  in
  let options =
    Tui_input.filter_options Tui_input.Reference "agent" agents
  in
  check "reference still capped at 10" (List.length options = 10)
