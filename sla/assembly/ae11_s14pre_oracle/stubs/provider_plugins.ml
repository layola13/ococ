(* AE11-S14-PRE oracle stub: Provider_plugins.Claude_agent copied
   verbatim from lib/provider_plugins.ml at e5af7620 (lines 803-882). *)
module Claude_agent = struct
  let provider_id = "claude-agent"
  let integration_name = "Claude Agent"
  let setup_url = "https://code.claude.com/docs/en/setup"

  (* tools/names.ts: offered tools are exposed to Claude Code as
     MCP tools under this prefix; the short name keeps the full
     name within 64 chars. A name that is already short and made
     of [a-zA-Z0-9_-] passes through; anything else is sanitized
     and suffixed with the first 10 hex chars of its sha256 so
     distinct names stay distinct. *)
  let tool_prefix = "mcp__opencode__"

  let short_tool_name name =
    let limit = 64 - String.length tool_prefix in
    let valid_char = function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' -> true
      | _ -> false
    in
    let rec all_valid i =
      i >= String.length name || (valid_char name.[i] && all_valid (i + 1))
    in
    if
      String.length name > 0
      && String.length name <= limit
      && all_valid 0
    then name
    else
      let sanitized =
        String.map (fun c -> if valid_char c then c else '_') name
      in
      let keep = min (String.length sanitized) (limit - 11) in
      String.sub sanitized 0 keep
      ^ "_"
      ^ String.sub (Provider_bedrock.sha256_hex name) 0 10

  (* Undefined for a tool we did not offer: Claude Code answers
     those calls itself, without our hooks or server. *)
  let original_tool_name name tools =
    List.find_opt (fun tool -> tool_prefix ^ short_tool_name tool = name) tools

  (* query-options.ts toolAliases: Claude Code also accepts the
     bare short name and resolves it to the MCP name for hooks
     and the tool server. No tools, no aliases; a short name
     already carrying the prefix gets no self-alias; a repeated
     short name keeps the later tool's mapping. *)
  let tool_aliases tools =
    match tools with
    | [] -> None
    | _ ->
        let add aliases tool =
          let name = short_tool_name tool in
          if String.starts_with ~prefix:tool_prefix name then aliases
          else if List.mem_assoc name aliases then
            List.map
              (fun (key, value) ->
                if key = name then (key, tool_prefix ^ name) else (key, value))
              aliases
          else aliases @ [ (name, tool_prefix ^ name) ]
        in
        Some (List.fold_left add [] tools)

  (* session.ts: Claude Code resolves aliases for hooks and MCP,
     but the assistant message keeps the model's spelling, so a
     bare tool_use name is rewritten to its MCP name here. *)
  let rewrite_bare_tool_name aliases name =
    match aliases with
    | None -> name
    | Some aliases -> Option.value (List.assoc_opt name aliases) ~default:name

  (* claude-agent-error.ts: the rejected usage window rides on
     quota errors as JSON so plugins can read the window and its
     reset without parsing the message; only a limited error
     with a reported window carries a body. *)
  let quota_body ~limited ~rejected =
    if limited then Option.map Json.to_string rejected else None
end

(* ---------- attribution.ts ---------- *)

