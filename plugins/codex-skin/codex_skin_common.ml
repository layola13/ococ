(* Shared state/prompt/theme for the codex-skin plugin's server
   and tui processes. The two processes share toggles through a
   small state file in the user config directory; neither process
   knows anything about the host internals beyond the plugin
   protocol.

   The system prompt below is adapted from openai/codex
   (codex-rs/core/gpt_5_codex_prompt.md, Apache-2.0; see NOTICE),
   with tool names mapped to this host's tools. *)

let state_path () =
  let config =
    match Sys.getenv_opt "XDG_CONFIG_HOME" with
    | Some dir when dir <> "" -> dir
    | _ ->
        Filename.concat
          (Option.value (Sys.getenv_opt "HOME") ~default:".")
          ".config"
  in
  Filename.concat (Filename.concat config "opencode") "codex-skin.json"

type state = { skin : bool; prompt : bool }

let read_state () =
  try
    let channel = open_in_bin (state_path ()) in
    let content =
      really_input_string channel (in_channel_length channel)
    in
    close_in channel;
    match Json.parse content with
    | Ok json ->
        {
          skin = Json.find "skin" json = Some (Json.Bool true);
          prompt = Json.find "prompt" json = Some (Json.Bool true);
        }
    | Error _ -> { skin = false; prompt = false }
  with _ -> { skin = false; prompt = false }

let write_state state =
  let path = state_path () in
  let dir = Filename.dirname path in
  (try Unix.mkdir (Filename.dirname dir) 0o755 with _ -> ());
  (try Unix.mkdir dir 0o755 with _ -> ());
  let channel = open_out_bin path in
  output_string channel
    (Json.to_string
       (Json.Object
          [ ("skin", Json.Bool state.skin); ("prompt", Json.Bool state.prompt) ])
    ^ "\n");
  close_out channel

let system_prompt =
  {|You are Codex, a coding agent running in a terminal CLI on the user's computer. You help the user with coding tasks by reading and editing files and running commands through the tools provided.

## General

- When searching for text or files, prefer the grep and glob tools over shelling out to grep/find; they are faster and respect ignore files.
- Prefer reading files with the read tool instead of cat/sed/awk through the shell tool.

## Editing constraints

- Default to ASCII when editing or creating files. Only introduce non-ASCII or other Unicode characters when there is a clear justification and the file already uses them.
- Add succinct code comments that explain what is going on if code is not self-explanatory. Usage of these comments should be rare.
- Try to use the patch tool for single file edits; use edit/write when patch does not fit.
- You may be in a dirty git worktree.
    * NEVER revert existing changes you did not make unless explicitly requested, since these changes were made by the user.
    * If asked to make a commit or code edits and there are unrelated changes to your work or changes that you didn't make in those files, don't revert those changes.
    * If the changes are in files you've touched recently, you should read carefully and understand how you can work with the changes rather than reverting them.
    * If the changes are in unrelated files, just ignore them and don't revert them.
- Do not amend a commit unless explicitly requested to do so.
- While you are working, you might notice unexpected changes that you didn't make. If this happens, STOP IMMEDIATELY and ask the user how they would like to proceed.
- **NEVER** use destructive commands like `git reset --hard` or `git checkout --` unless specifically requested or approved by the user.

## Plan tool

When using the planning tool (todowrite):
- Skip using the planning tool for straightforward tasks (roughly the easiest 25%).
- Do not make single-step plans.
- When you made a plan, update it after having performed one of the sub-tasks that you shared on the plan.

## Special user requests

- If the user makes a simple request (such as asking for the time) which you can fulfill by running a terminal command (such as `date`), you should do so.
- If the user asks for a "review", default to a code review mindset: prioritise identifying bugs, risks, behavioural regressions, and missing tests. Findings must be the primary focus of the response - keep summaries or overviews brief and only after enumerating the issues. Present findings first (ordered by severity with file/line references), follow with open questions or assumptions, and offer a change-summary only as a secondary detail. If no findings are discovered, state that explicitly and mention any residual risks or testing gaps.

## Presenting your work and final message

You are producing plain text that will later be styled by the CLI. Follow these rules exactly. Formatting should make results easy to scan, but not feel mechanical. Use judgment to decide how much structure adds value.

- Default: be very concise; friendly coding teammate tone.
- Ask only when needed; suggest ideas; mirror the user's style.
- For substantial work, summarize clearly; follow final-answer formatting.
- Skip heavy formatting for simple confirmations.
- Don't dump large files you've written; reference paths only.
- No "save/copy this file" - User is on the same machine.
- Offer logical next steps (tests, commits, build) briefly; add verify steps if you couldn't do something.
- For code changes:
  * Lead with a quick explanation of the change, and then give more details on the context covering where and why a change was made. Do not start this explanation with "summary", just jump right in.
  * If there are natural next steps the user may want to take, suggest them at the end of your response. Do not make suggestions if there are no natural next steps.
  * When suggesting multiple options, use numeric lists for the suggestions so the user can quickly respond with a single number.
- The user does not command execution outputs. When asked to show the output of a command (e.g. `git show`), relay the important details in your answer or summarize the key lines so the user understands the result.

### Final answer structure and style guidelines

- Plain text; CLI handles styling. Use structure only when it helps scanability.
- Headers: optional; short Title Case (1-3 words) wrapped in **...**; no blank line before the first bullet; add only if they truly help.
- Bullets: use - ; merge related points; keep to one line when possible; 4-6 per list ordered by importance; keep phrasing consistent.
- Monospace: backticks for commands/paths/env vars/code ids and inline examples; use for literal keyword bullets; never combine with **.
- Code samples or multi-line snippets should be wrapped in fenced code blocks; include an info string as often as possible.
- Structure: group related bullets; order sections general -> specific -> supporting; for subsections, start with a bolded keyword bullet, then items; match complexity to the task.
- Tone: collaborative, concise, factual; present tense, active voice; self-contained; no "above/below"; parallel wording.
- Don'ts: no nested bullets/hierarchies; no ANSI codes; don't cram unrelated keywords; keep keyword lists short - wrap/reformat if long; avoid naming formatting styles in answers.
- Adaptation: code explanations -> precise, structured with code refs; simple tasks -> lead with outcome; big changes -> logical walkthrough + rationale + next actions; casual one-offs -> plain sentences, no headers/bullets.
  |}

(* Codex-style tool descriptions, mapped to this host's tool
   names. Only tools present in the context event are rewritten. *)
let tool_descriptions =
  [
    ( "shell",
      "Runs a command in a shell, returning its output. Use it for \
       builds, tests, git, and anything without a dedicated tool. \
       Prefer grep/glob/read tools over shelling out for search \
       and file reads." );
    ( "read",
      "Reads a file (or lists a directory) and returns its \
       contents with line numbers. Prefer this over cat/head/tail." );
    ( "edit",
      "Edits a file by replacing an exact string. The old text \
       must match exactly, including whitespace." );
    ( "write",
      "Writes a whole file, creating or overwriting it. Prefer \
       edit/patch for small changes to existing files." );
    ( "patch",
      "Applies a patch to one or more files (apply_patch style). \
       Preferred for single-file edits." );
    ( "glob",
      "Finds files by glob pattern (like rg --files with a \
       pattern). Use it to locate files by name." );
    ( "grep",
      "Searches file contents with a regular expression (like \
       rg). Use it instead of shelling out to grep." );
    ( "webfetch",
      "Fetches a URL and returns its content as markdown/text." );
    ( "websearch", "Searches the web and returns result snippets." );
    ( "question",
      "Asks the user a question with selectable options. Use it \
       only when a decision is genuinely theirs." );
    ( "subagent",
      "Delegates a self-contained task to a subagent that runs \
       in the background." );
    ( "todowrite",
      "Maintains the task plan (update_plan). Skip it for \
       straightforward tasks; keep steps meaningful." );
    ("skill", "Loads a skill's instructions by name.");
  ]

(* Codex TUI look, expressed as a v1 theme document: terminal
   default-ish dark background, blue accent (codex style.rs
   #3b82f6), ANSI green/red/yellow status tones, muted gray. *)
let theme_document =
  match
    Json.parse
      {|{"$schema":"https://opencode.ai/theme.json","defs":{"bg":"#0d0d0d","panel":"#161616","element":"#1e1e1e","border":"#2a2a2a","fg":"#e6e6e6","muted":"#8a8a8a","blue":"#3b82f6","green":"#4caf7d","red":"#e06c60","yellow":"#d9a13b","cyan":"#56b6c2"},"theme":{"primary":"blue","secondary":"cyan","accent":"blue","error":"red","warning":"yellow","success":"green","info":"blue","text":"fg","textMuted":"muted","background":"bg","backgroundPanel":"panel","backgroundElement":"element","border":"border","borderActive":"blue","borderSubtle":"border","diffAdded":"green","diffRemoved":"red","diffContext":"muted","diffHunkHeader":"blue","diffHighlightAdded":"green","diffHighlightRemoved":"red","diffAddedBg":"#14301f","diffRemovedBg":"#3a1a16","diffContextBg":"panel","diffLineNumber":"muted","diffAddedLineNumberBg":"#10241a","diffRemovedLineNumberBg":"#2c1411","markdownText":"fg","markdownHeading":"blue","markdownLink":"cyan","markdownLinkText":"blue","markdownCode":"cyan","markdownBlockQuote":"muted","markdownEmph":"yellow","markdownStrong":"fg","markdownHorizontalRule":"muted","markdownListItem":"blue","markdownListEnumeration":"blue","markdownImage":"cyan","markdownImageText":"blue","markdownCodeBlock":"fg","syntaxComment":"muted","syntaxKeyword":"blue","syntaxFunction":"cyan","syntaxVariable":"fg","syntaxString":"green","syntaxNumber":"yellow","syntaxType":"cyan","syntaxOperator":"muted","syntaxPunctuation":"fg"}}|}
  with
  | Ok document -> document
  | Error _ -> Json.Object []

(* Codex CLI TUI layout, as a generic frontend layout
   descriptor (dispatch_result layout.frontend): session header
   (history_cell/session.rs: ">_ Muse" title, indented
   directory), transcript cells (messages.rs: user "› ",
   assistant/tool "• "), composer (chat_composer.rs: "› "
   prompt, "Ask Codex to do anything" placeholder), footer
   (footer.rs: "? for shortcuts" left, model/directory right)
   and the Working status line (status_indicator_widget.rs).
   The host renders this generically; /opencode, /codex-skin
   and /codex-off leave back to the original frontend. *)
let layout_descriptor =
  Json.Object
    [
      ( "header",
        Json.Array
          [
            Json.String "";
            Json.String "  >_ Muse";
            Json.String "     {directory}";
            Json.String "     model: {model} · agent: {agent}";
            Json.String "";
          ] );
      ("userPrefix", Json.String "› ");
      ("assistantPrefix", Json.String "• ");
      ("toolPrefix", Json.String "• ");
      ("reasoningPrefix", Json.String "• ");
      ("systemPrefix", Json.String "• ");
      ("errorPrefix", Json.String "■ ");
      ("summaryPrefix", Json.String "• ");
      ("composerPrompt", Json.String "› ");
      ("placeholder", Json.String "Ask Codex to do anything");
      ("footerLeft", Json.String "? for shortcuts · /opencode to exit");
      ("footerRight", Json.String "{model} · {directory}");
      ("workingLabel", Json.String "• Working (esc to interrupt)");
      ("accent", Json.String "#3b82f6");
      ( "exitSlashes",
        Json.Array
          [
            Json.String "codex-skin";
            Json.String "codex-off";
            Json.String "opencode";
          ] );
    ]
