(* oracle_src tool_hooks.ml  *)
module Skill = struct
  let name = "skill"
  let id = "opencode.tool.skill"
  let description =
    String.concat "\n"
      [
        "Load a specialized skill's instructions and resources into the \
         current conversation when the task at hand matches its description.";
        "";
        "The skill ID must match an available skill or a skill explicitly \
         referenced by the user.";
      ]
  let input_description =
    "The ID of an available skill or a skill explicitly referenced by the user"
end

module Wait = struct
  let name = "wait"
  let id = "opencode.tool.wait"
  let description =
    "Pause until a background job you started finishes. Call it only when \
     you have no other work. It returns as soon as a job finishes, with \
     that job's result, when a user message or automation arrives, or \
     right away if nothing is running. After about 4.5 minutes it returns \
     with the jobs still running and how long each has run; call it again \
     to keep waiting. A result returned here isn't sent again as a \
     <background-result>."

  (* wait-guidance.ts waitOffered. *)
end

module Cancel = struct
  let name = "cancel"
  let id = "opencode.tool.cancel"
  let description =
    "Cancel background work by the id from its <background-result> tag or \
     the call that started it. A cancelled job sends no \
     <background-result>; this call's result is the last word on it."
  let input_description = "Ids of the background work to cancel."
end

module Env_secret = struct
  let name = "request_secret"
  let id = "opencode.tool.env-secret"
  let description =
    "Request a named environment secret (such as an API key) from the user \
     via a masked, write-only UI prompt.\n\
     Use this tool when a command or task requires an environment variable \
     secret (e.g. ELEVENLABS_API_KEY) that is not currently configured.\n\
     The user enters the secret directly into OpenCode's local secret \
     store; this tool returns only confirmation that it is set and injected \
     into shell commands (outputs are best-effort scrubbed)."
  let name_description =
    "Environment variable name to request (uppercase POSIX identifier, \
     e.g. ELEVENLABS_API_KEY)"
  let reason_description =
    "Short explanation shown to the user describing why this secret is needed"
  let scope_description =
    "Suggested scope for storing the secret: project (default) or global"

  (* EnvSecret.Name: ^[A-Z_][A-Z0-9_]*$, 1..128 chars. *)
end
