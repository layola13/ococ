(* Differential oracle driver: same case table as src/main.rt,
   run against the frozen OCaml lib/tool_model_policy.ml. *)
open Tool_model_policy

let models =
  [
    None;
    Some { id = "gpt-5"; model_id = "gpt-5" };
    Some { id = "GPT-5-Codex"; model_id = "openai/gpt-5-codex" };
    Some { id = "gpt-4o"; model_id = "gpt-4o" };
    Some { id = "gpt-oss-120b"; model_id = "gpt-oss-120b" };
    Some
      { id = "claude-sonnet-4"; model_id = "anthropic/claude-sonnet-4" };
    Some { id = ""; model_id = "gpt-5" };
    Some { id = "gpt-4"; model_id = "gpt-5" };
    Some { id = "gpt-5"; model_id = "oss-variant" };
    Some { id = "GPT-"; model_id = "" };
    Some { id = "gpt"; model_id = "gpt" };
    Some { id = "caf\xc3\xa9-gpt-5"; model_id = "caf\xc3\xa9" };
    Some { id = "oss"; model_id = "oss" };
    Some { id = "my-gpt-40"; model_id = "my-gpt-40" };
  ]

let () =
  let idx = ref 0 in
  List.iter
    (fun model ->
      List.iter
        (fun websearch ->
          List.iter
            (fun full_codemode ->
              let patch =
                match model with
                | Some m -> if uses_patch m then "1" else "0"
                | None -> "-"
              in
              let result = model_tools ?model ~websearch ~full_codemode () in
              Printf.printf "%d patch=%s hidden=[%s] direct=[%s]\n" !idx
                patch
                (String.concat "," result.hidden)
                (String.concat "," result.direct);
              incr idx)
            [ false; true ])
        [ false; true ])
    models
