(* oracle_src tool_namespace.ml  *)
type definition = {
  namespace : string;
  name : string;
  id : string;
  description : string;
  permission_action : string;
  idempotent : bool;
  pinned : bool;
  async_ : bool option;
  native : Message.json option;
}

let effective_name definition =
  String.map (fun c -> if c = '.' then '_' else c) definition.namespace
  ^ "_" ^ definition.name

let qualified_path definition = definition.namespace ^ "." ^ definition.name

let namespace_descriptions =
  [
    ( "opencode",
      "Tools for managing OpenCode itself, such as working with sessions and \
       worktrees, searching the available models, and reading MCP resources." );
    ( "machine",
      "The other computers this server can work on. See which machines exist \
       and which are connected, to pick one or to run the same thing on \
       several. Use a machine by naming it in a path, such as `gpu:~/project`, \
       for the file tools or as the shell tool's workdir. Copy or move a file \
       between two machines, or between a machine and this server (an \
       unprefixed path, or `local:...`), or map a port on one to a port on \
       another. Two machines connect to each other directly for a transfer; a \
       transfer with this server streams through the server." );
    ( "automation",
      "Schedule recurring or one-off jobs (cron jobs, timers, reminders). Each \
       one runs a prompt or Code Mode action at a time, every interval, on a \
       cron or when a connected MCP server pushes an event. Use these when the \
       user asks you to schedule, remind, repeat or check back on something, \
       instead of waiting, sleeping or polling." );
  ]

let def ~namespace ~name ~id ~description ?permission_action
    ?(idempotent = false) ?(pinned = false) ?async_ ?native () =
  let definition =
    {
      namespace;
      name;
      id;
      description;
      permission_action = "";
      idempotent;
      pinned;
      async_;
      native;
    }
  in
  {
    definition with
    permission_action =
      Option.value permission_action ~default:(effective_name definition);
  }

let definitions =
  [
    (* tool/plugin/opencode.ts (id opencode.tools) *)
    def ~namespace:"opencode.session" ~name:"rename" ~id:"opencode.tools"
      ~description:
        "Rename a session, or omit sessionID to rename the current session. \
         Use a short, specific title that summarizes the work being done."
      ();
    def ~namespace:"opencode.session" ~name:"move" ~id:"opencode.tools"
      ~description:
        "Move a session to another directory, or omit sessionID to move the \
         current session. The current session moves at the next safe boundary; \
         do not run destination-dependent tools in the same execute call."
      ~pinned:true ();
    def ~namespace:"opencode" ~name:"worktree_create" ~id:"opencode.tools"
      ~description:"Create a named worktree. Returns its directory."
      ~pinned:true ();
    def ~namespace:"opencode" ~name:"worktree_list" ~id:"opencode.tools"
      ~description:"List a repository's worktrees." ~pinned:true
      ~idempotent:true ();
    def ~namespace:"opencode" ~name:"worktree_remove" ~id:"opencode.tools"
      ~description:
        "Remove a worktree. The repository location selects configuration; \
         directory identifies the worktree to remove."
      ~permission_action:"edit" ~pinned:true ();
    def ~namespace:"opencode" ~name:"models" ~id:"opencode.tools"
      ~description:
        "Search the models available to use. Use this to turn a model name the \
         user mentions into an exact reference for a tool that takes a model. \
         Check your own provider first. Prefer the standard offering unless \
         the user explicitly requests another tier. Use the listed pricing to \
         compare costs when available; missing pricing does not mean free."
      ~idempotent:true ();
    (* tool/plugin/cross-session.ts *)
    def ~namespace:"opencode.session" ~name:"create"
      ~id:"opencode.tool.cross-session"
      ~description:
        "Create independent sessions in existing directories only when \
         explicitly requested by the user. Use the built-in subagent tool for \
         ordinary delegation; subagents return results through their normal \
         final response, not session prompting tools."
      ~pinned:true ();
    def ~namespace:"opencode.session" ~name:"prompt"
      ~id:"opencode.tool.cross-session"
      ~description:
        "Send a user-requested instruction to another independent session, \
         immediately or queued. Use only when the user asks for cross-session \
         communication or it is necessary within an explicitly requested \
         cross-session workflow."
      ();
    (* tool/plugin/session-search.ts *)
    def ~namespace:"opencode.session" ~name:"search"
      ~id:"opencode.tool.session-search"
      ~description:
        "Find the user's past sessions, in this project unless scope is \
         \"all\". With query: full-text search over session titles, user and \
         assistant messages, and compaction summaries. Matches any query word, \
         ranked so messages with more and rarer words come first; supports \
         \"exact phrase\", prefix*, AND, OR, NOT. Returns the best-matching \
         sessions with up to 3 snippets and messageIDs each. Without query: \
         lists sessions, most recently updated first. Filter either way by \
         directory. Follow up with opencode.session.read({ sessionID, \
         messageID })."
      ~idempotent:true ();
    def ~namespace:"opencode.session" ~name:"read"
      ~id:"opencode.tool.session-search"
      ~description:
        "Read messages from one session, including history from before \
         compaction. With messageID (from opencode.session.search), returns \
         messages around it; direction \"before\" or \"after\" reads only one \
         side. Without messageID, reads the newest messages, or the oldest \
         with direction \"after\". Tool calls are one-line summaries in calls \
         unless full is true. To keep reading, pass older as messageID with \
         direction \"before\", or newer with direction \"after\"; pages never \
         repeat."
      ~idempotent:true ();
    (* tool/plugin/session-interrupt.ts *)
    def ~namespace:"opencode.session" ~name:"interrupt"
      ~id:"opencode.tool.session-interrupt"
      ~description:
        "Interrupt a session, and stop its background commands and subagents \
         too."
      ();
    (* tool/plugin/artifact.ts; create's description is rendered from
       the active providers at registration (renderCreateDescription),
       [artifact_create_description] below. *)
    def ~namespace:"opencode" ~name:"artifact_create"
      ~id:"opencode.tool.artifact"
      ~description:"Publish a new artifact to the default artifact provider or a named override."
      ();
    def ~namespace:"opencode" ~name:"artifact_read"
      ~id:"opencode.tool.artifact"
      ~description:
        "Read an artifact's metadata and file contents so you can inspect or \
         update it. Binary files and text past 64 KiB a file or 256 KiB in all \
         are listed in omitted with their byte size instead."
      ~idempotent:true ();
    def ~namespace:"opencode" ~name:"artifact_update"
      ~id:"opencode.tool.artifact"
      ~description:
        "Replace an existing artifact's files at the same ID and URL. Files a \
         read listed in omitted are kept unless you send that path, and can be \
         overwritten but not deleted; text files you were shown and leave out \
         are removed. A directory is the whole artifact, so a file it no \
         longer has is removed."
      ();
    def ~namespace:"opencode" ~name:"artifact_delete"
      ~id:"opencode.tool.artifact"
      ~description:"Delete an artifact and remove its stored copy." ();
    (* tool/plugin/mcp-resource.ts, mcp-events.ts *)
    def ~namespace:"opencode" ~name:"list_mcp_resources"
      ~id:"opencode.tools.mcp-resources"
      ~description:
        "List documents, records, and other data exposed by MCP servers. Use \
         this when the user refers to something that is not a local file, such \
         as a URI with a custom scheme, then load a match with \
         read_mcp_resource. Each entry names the server to read it from. \
         Templates are resources addressed by a parameter such as a record ID; \
         fill in the uriTemplate placeholders before reading."
      ~idempotent:true ();
    def ~namespace:"opencode" ~name:"read_mcp_resource"
      ~id:"opencode.tools.mcp-resources"
      ~description:
        "Read one MCP resource by server and URI. Not for local files. Always \
         return the full contents rather than slicing or filtering them; \
         oversized output is truncated automatically and the full content is \
         saved to a file you can read. Images and PDFs are shown to you \
         directly."
      ~idempotent:true ();
    def ~namespace:"opencode" ~name:"list_mcp_events"
      ~id:"opencode.tools.mcp-events"
      ~description:
        "List the events an MCP server sends. Use one as an automation's event \
         trigger."
      ~idempotent:true ();
    (* tool/plugin/machine.ts *)
    def ~namespace:"machine" ~name:"list" ~id:"opencode.tool.machine"
      ~description:
        "List the machines: each one's name (`id`) and `status`: `online` with \
         its system, chip and worker version (`os`, `arch`, `version`), \
         `offline`, `unpaired` while it is still waiting to join, or \
         `incompatible` with the `reason` its worker was refused."
      ~idempotent:true ();
    def ~namespace:"machine" ~name:"copy" ~id:"opencode.tool.machine"
      ~description:
        "Copy one file between two machines, or between a machine and this \
         server. A path names a machine (`gpu:~/data.bin`) or this server \
         (`/tmp/data.bin`, `local:~/data.bin`); two machines transfer directly, \
         while a transfer with this server streams through the server. Only \
         single files, not directories."
      ();
    def ~namespace:"machine" ~name:"move" ~id:"opencode.tool.machine"
      ~description:
        "Move one file between two machines, or between a machine and this \
         server. A path names a machine (`gpu:~/data.bin`) or this server \
         (`/tmp/data.bin`, `local:~/data.bin`); two machines transfer directly, \
         while a transfer with this server streams through the server. The \
         source is removed once the copy is written. Only single files, not \
         directories."
      ();
    def ~namespace:"machine" ~name:"forward" ~id:"opencode.tool.machine"
      ~description:
        "Map a loopback port on one machine to a loopback port on another: \
         each connection to `from` reaches `to`, directly between the two \
         machines, until `machine.unforward` or either machine disconnects. \
         Returns the forward's id."
      ();
    def ~namespace:"machine" ~name:"unforward" ~id:"opencode.tool.machine"
      ~description:"End a forward `machine.forward` started." ();
    (* tool/plugin/automation.ts *)
    def ~namespace:"automation" ~name:"create" ~id:"opencode.tool.automation"
      ~description:
        "Create an automation that runs a prompt, a Code Mode script, or a \
         shell command once at a set time, on an interval, on a cron, or when \
         an MCP server sends an event."
      ();
    def ~namespace:"automation" ~name:"update" ~id:"opencode.tool.automation"
      ~description:"Update an automation in place; omitted fields stay unchanged."
      ();
    def ~namespace:"automation" ~name:"list" ~id:"opencode.tool.automation"
      ~description:
        "List this project's automations with their status and next run, and \
         the current time."
      ~idempotent:true ();
    def ~namespace:"automation" ~name:"pause" ~id:"opencode.tool.automation"
      ~description:
        "Pause an automation. It keeps its settings and does not run until \
         resumed."
      ();
    def ~namespace:"automation" ~name:"resume" ~id:"opencode.tool.automation"
      ~description:
        "Resume a paused automation. A missed `at` runs once; repeating timers \
         resume at their next slot. Event watches request replay from their \
         saved cursor."
      ();
    def ~namespace:"automation" ~name:"delete" ~id:"opencode.tool.automation"
      ~description:"Delete an automation for good." ();
  ]

let find_effective name =
  List.find_opt (fun d -> effective_name d = name) definitions

type gates = {
  machines : bool;
  automations : bool;
  artifacts : bool;
  session_search : bool;
}

let all_gates =
  { machines = true; automations = true; artifacts = true; session_search = true }

(* Registration also depends on the environment: move/worktree
   and cross-session need the server's local host filesystem
   (environment.local); machine and automation need the local
   environment id (a bare server Location keeps them, a workspace
   sandbox gets neither). *)

let enabled ?(local = true) ?(local_id = true) gates definition =
  match definition.namespace with
  | "machine" -> gates.machines && local_id
  | "automation" -> gates.automations && local_id
  | _ ->
      if String.starts_with ~prefix:"artifact_" definition.name then
        gates.artifacts
      else if
        definition.namespace = "opencode.session"
        && (definition.name = "search" || definition.name = "read")
      then gates.session_search
      else if
        (definition.namespace = "opencode.session"
        && List.mem definition.name [ "move"; "create"; "prompt" ])
        || (definition.namespace = "opencode"
           && String.starts_with ~prefix:"worktree_" definition.name)
      then local
      else true

let enabled_definitions ?local ?local_id gates =
  List.filter (enabled ?local ?local_id gates) definitions

(* ---------- leaf validation / content (original wording) ---------- *)
