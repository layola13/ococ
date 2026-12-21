(* oracle_src tool_loop.ml  *)
type codemode_option = Direct | Codemode | Full_codemode

type definition = {
  (* Effective (direct model) name: namespace tools flatten to
     [<namespace with dots as underscores>_<leaf>] (tool/runtime.ts
     effectiveName). *)
  name : string;
  id : string;
  description : string;
  (* options.codemode.description override shown in the Code Mode
     catalog/search instead of [description] (read/edit/write/
     patch/shell under full_codemode). *)
  codemode_description : string option;
  permission_action : string;
  codemode : codemode_option;
  namespace : string option;
  leaf_name : string;
  idempotent : bool;
  pinned : bool;
  (* ToolDefinition.async / native (ai schema/tools.ts): async
     tools may answer running-then-final; native present makes a
     provider-hosted tool. Built-ins declare neither. *)
  async_ : bool option;
  native : Message.json option;
  (* ToolDefinition.freeform: patch declares lark grammar
     (tool/plugin/patch.ts); other built-ins declare none. *)
  freeform : Ai_freeform.format option;
}

let definition ~name ~id ~description ~permission_action ~codemode
    ?codemode_description ?(pinned = false) ?async_ ?native ?freeform () =
  {
    name;
    id;
    description;
    codemode_description;
    permission_action;
    codemode;
    namespace = None;
    leaf_name = name;
    idempotent = false;
    pinned;
    async_;
    native;
    freeform;
  }

(* Code Mode path: tools.<namespace>.<leaf>, or the bare name. *)

let qualified_path (definition : definition) =
  match definition.namespace with
  | Some namespace -> namespace ^ "." ^ definition.leaf_name
  | None -> definition.name

let registry =
  [
    definition ~name:Tool_read.name ~id:Tool_read.id
      ~description:Tool_read.description
      ~codemode_description:Tool_read.codemode_description
      ~permission_action:"read" ~codemode:Full_codemode ~pinned:true ();
    definition ~name:Tool_glob.name ~id:Tool_glob.id
      ~description:Tool_glob.description ~permission_action:"glob"
      ~codemode:Direct ();
    definition ~name:Tool_grep.name ~id:Tool_grep.id
      ~description:Tool_grep.description ~permission_action:"grep"
      ~codemode:Direct ();
    definition ~name:Tool_edit.Edit.name ~id:Tool_edit.Edit.id
      ~description:Tool_edit.Edit.description
      ~codemode_description:Tool_edit.Edit.codemode_description
      ~permission_action:Tool_edit.Edit.permission_action
      ~codemode:Full_codemode ~pinned:true ();
    definition ~name:Tool_edit.Write.name ~id:Tool_edit.Write.id
      ~description:Tool_edit.Write.description
      ~codemode_description:Tool_edit.Write.codemode_description
      ~permission_action:Tool_edit.Write.permission_action
      ~codemode:Full_codemode ~pinned:true ();
    definition ~name:Tool_patch.name ~id:Tool_patch.id
      ~description:Tool_patch.description
      ~codemode_description:Tool_patch.codemode_description
      ~permission_action:Tool_patch.permission_action
      ~codemode:Full_codemode ~pinned:true
      ~freeform:(Ai_freeform.Lark { grammar = Tool_patch.grammar; field = None })
      ();
    definition ~name:Tool_bash.name ~id:Tool_bash.id
      ~description:(Tool_bash.description ())
      ~codemode_description:(Tool_bash.codemode_description ())
      ~permission_action:"shell" ~codemode:Full_codemode ~pinned:true ();
    (* codemode:false built-ins (tool/plugin/{question,subagent,
       todo,webfetch}.ts); todowrite only registers under the
       opt-in todo flag, filtered in Runner_provider.model_tools. *)
    definition ~name:Tool_task.Question.name ~id:Tool_task.Question.id
      ~description:Tool_task.Question.description
      ~permission_action:"question" ~codemode:Direct ();
    definition ~name:Tool_task.Subagent.name ~id:Tool_task.Subagent.id
      ~description:(Tool_task.Subagent.description ())
      ~permission_action:"subagent" ~codemode:Direct ();
    definition ~name:Tool_task.Todo.name ~id:Tool_task.Todo.id
      ~description:Tool_task.Todo.description
      ~permission_action:"todowrite" ~codemode:Direct ();
    definition ~name:Tool_web.Webfetch.name ~id:Tool_web.Webfetch.id
      ~description:Tool_web.Webfetch.description
      ~permission_action:"webfetch" ~codemode:Direct ();
    definition ~name:Tool_web.Websearch.name ~id:Tool_web.Websearch.id
      ~description:(Tool_web.Websearch.description ())
      ~permission_action:"websearch" ~codemode:Full_codemode ~pinned:true
      ();
    (* codemode:false host-hook built-ins (tool/plugin/{skill,wait,
       cancel,env-secret}.ts); wait/cancel/request_secret register
       only under their flags, filtered in
       Runner_provider.model_tools. *)
    definition ~name:Tool_hooks.Skill.name ~id:Tool_hooks.Skill.id
      ~description:Tool_hooks.Skill.description ~permission_action:"skill"
      ~codemode:Direct ();
    definition ~name:Tool_hooks.Wait.name ~id:Tool_hooks.Wait.id
      ~description:Tool_hooks.Wait.description ~permission_action:"wait"
      ~codemode:Direct ();
    definition ~name:Tool_hooks.Cancel.name ~id:Tool_hooks.Cancel.id
      ~description:Tool_hooks.Cancel.description
      ~permission_action:"cancel" ~codemode:Direct ();
    definition ~name:Tool_hooks.Env_secret.name
      ~id:Tool_hooks.Env_secret.id
      ~description:Tool_hooks.Env_secret.description
      ~permission_action:"request_secret" ~codemode:Direct ();
    (* codemode:{pinned:true} media tools (tool/plugin/{image,
       video}-generate.ts); each registers only while a model of
       its type is available and experimental.<kind>_generate is
       not false, filtered in Runner_provider.model_tools and
       Codemode_exec.registry_entries. *)
    definition ~name:Tool_media.Image.name ~id:Tool_media.Image.id
      ~description:Tool_media.Image.description
      ~permission_action:"generate_image" ~codemode:Codemode ~pinned:true
      ();
    definition ~name:Tool_media.Video.name ~id:Tool_media.Video.id
      ~description:Tool_media.Video.description
      ~permission_action:"generate_video" ~codemode:Codemode ~pinned:true
      ();
    (* codemode:true cd (machines flag) / classify (decision model
       available); filtered in Runner_provider.model_tools and
       Codemode_exec.registry_entries. *)
    definition ~name:Tool_cd_classify.Cd.name ~id:Tool_cd_classify.Cd.id
      ~description:Tool_cd_classify.Cd.description ~permission_action:"cd"
      ~codemode:Codemode ();
    definition ~name:Tool_cd_classify.Classify.name
      ~id:Tool_cd_classify.Classify.id
      ~description:Tool_cd_classify.Classify.description
      ~permission_action:"classify" ~codemode:Codemode ();
  ]
  @ List.map
      (fun (d : Tool_namespace.definition) ->
        {
          name = Tool_namespace.effective_name d;
          id = d.id;
          description = d.description;
          codemode_description = None;
          permission_action = d.permission_action;
          codemode = Codemode;
          namespace = Some d.namespace;
          leaf_name = d.name;
          idempotent = d.idempotent;
          pinned = d.pinned;
          async_ = d.async_;
          native = d.native;
          freeform = None;
        })
      Tool_namespace.definitions

let names = List.map (fun definition -> definition.name) registry

let find name = List.find_opt (fun definition -> definition.name = name) registry

(* runner/llm.ts: appended as an assistant message on the final
   step of the agent's step allowance. *)
