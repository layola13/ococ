(* oracle_src tool_task.ml  *)
module Question = struct
  let name = "question"
  let id = "opencode.tool.question"
  let description =
    {|Use this tool when you genuinely need a decision or clarification from the user, whether before starting, while working, or at the end of a turn. This allows you to:
1. Gather user preferences or requirements
2. Clarify ambiguous instructions
3. Get decisions on implementation or plan choices
4. Offer choices to the user about what direction or next step to take.

Usage notes:
- Only ask when the answer cannot be resolved from the codebase or context
- A "Type your own answer" option is added automatically; don't include a separate option for free form answers
- Set `multiple: true` to allow selecting more than one option
- If you recommend a specific option, make that the first option in the list and add "(Recommended)" at the end of the label|}
end

module Subagent = struct
  let name = "subagent"
  let id = "opencode.tool.subagent"
  let field_descriptions =
    [
      ( "agent",
        "The type of specialized agent to use for this task. If the user \
         asks for a subagent by a name that is not one of the available \
         subagents, they most likely mean a model: pick a suitable agent \
         and pass the name through the model parameter instead." );
      ("description", "A short 3-5 word label for the task, displayed to the user");
      ("prompt", "The task for the subagent to perform");
      ( "model",
        "NEVER set this unless the user explicitly asks for a particular \
         model or variant. It must be a chat model; image and decision \
         models can't run subagents. The value is written as \
         \"providerID/modelID\", or \"providerID/modelID#variant\" to \
         include a variant. Do not guess the ID: look the model up with \
         the models tool, filtering to your own provider first." );
      ( "sessionID",
        "Send a follow-up to an existing subagent, running or finished. \
         Omit to start a new one." );
    ]
  let description ?(wait = false) ?(join = false) () =
    String.concat "\n"
      [
        "Spawns an agent in a child session to work on the specified task.";
        (if join then
           "Subagents always run in the background: the call returns \
            immediately with a sessionID, and you receive a \
            `<background-result kind=\"subagent\">` message when the child \
            goes idle."
         else
           "Subagents always run in the background: the call returns \
            immediately with a sessionID, and you receive a \
            `<background-result kind=\"subagent\">` message each time the \
            child goes idle, including after later work.");
        (if wait then
           "Keep working on non-overlapping tasks, or call `wait` when you \
            have nothing else to do. Do not sleep, poll, or proactively \
            check on the child's progress."
         else
           "Keep working on non-overlapping tasks, or briefly tell the user \
            what you launched and end your response. Do not sleep, poll, or \
            proactively check on the child's progress.");
        "New child sessions start with fresh context, so include all \
         relevant context and instructions when you don't pass a sessionID.";
        "Pass the returned sessionID to continue that specific child \
         conversation. A follow-up to a running child joins its current \
         run.";
      ]
end

module Todo = struct
  let name = "todowrite"
  let id = "opencode.tool.todo"
  let description =
    {|Create and update a todo list for the current session. The user sees it as your working plan.

Use it proactively when a task has 3 or more distinct steps, or when the user gives several tasks or asks for a todo list. Skip it for a single simple task or a purely conversational request. When in doubt, use it.

- Send the full list on every call; it replaces the previous one.
- Mark items `in_progress` when you start them and `completed` as soon as they're actually done.
- Only call it when the list changes.
|}
end
