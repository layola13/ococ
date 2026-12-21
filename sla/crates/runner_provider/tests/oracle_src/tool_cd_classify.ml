(* oracle_src tool_cd_classify.ml  *)
module Cd = struct
  let name = "cd"
  let id = "opencode.tool.cd"
  let description =
    "Change this session's working directory. Plain paths resolve in the \
     current working directory's environment; use `local:/path` (or `null` \
     to reset to the session default) to return to the server host, \
     `gpu:/work/app` for a paired computer, or `wrk_\xe2\x80\xa6:/workspace` \
     for a sandbox. Takes effect from the next step (other tool calls in \
     the same step keep the current working directory). Loads the new \
     directory's AGENTS.md automatically; project .opencode/ plugins stay \
     with the session's Location."
  let path_description =
    "Target directory: a path in the current working directory's \
     environment (absolute, relative, or ~/…), an explicit computer path \
     (`local:/path`, `gpu:/work/app`, `gpu:~/project`, or \
     `wrk_…:/workspace`), or `null` to reset to the session's default \
     directory."
end

module Classify = struct
  let name = "classify"
  let id = "opencode.tool.classify"
  let description =
    String.concat "\n"
      [
        "A fast classifier: labels content, answers yes/no and rates on a \
         scale, with probabilities instead of text. It can't reason or \
         write.";
        "Use it instead of judging items yourself to label, filter or rate \
         many of them, or for a calibrated yes/no.";
        "\"predicate\": how likely a statement is true. \"choice\": one \
         value from a fixed set. \"score\": ordered levels, lowest first.";
        "Split vague judgments into small checkable ones and combine them \
         in code: instead of \"Is this review negative?\", ask \"The \
         reviewer asks for a refund.\", \"The reviewer mentions a defect.\" \
         and score their tone.";
        "Ask every question about one input in one call; run inputs in \
         parallel.";
      ]
  let input_description = "The content to classify: text, parts, or one JSON object."
  let questions_description = "Unique names; answers are keyed by name."
  let model_description =
    "Omit unless the user names a decision model (\"providerID/modelID\")."
end
