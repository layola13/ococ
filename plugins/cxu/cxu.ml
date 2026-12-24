(* cxu standalone CLI for terminal use, scripting and
   testing. The TUI surface is the panel slash commands
   (/cxu-replay /cxu-git /cxu-explorer /cxu-theme /cxu-lang
   /cxu-splitview); this CLI keeps subcommands:
   cxu add <name> <baseUrl> [apiKey] [protocol]
   cxu list | show <provider> | sync | ...
   cxu theme list|use <id>|install|restore|mode|status|...
   cxu lang [code] | cxu git ... | cxu explorer ... *)
let () =
  let argv = Array.to_list Sys.argv in
  match argv with
  | _ :: "gateway-serve" :: _ -> Cxu_common.gateway_serve ()
  | _ :: ("console" | "cxu-console") :: "watch" :: rest ->
      (* badge line every interval (default 15s, the cxu
         poll interval); count 0 = until Ctrl-C *)
      let interval =
        match rest with
        | value :: _ ->
            Option.value (float_of_string_opt value)
              ~default:15.
        | [] -> 15.
      in
      let count =
        match rest with
        | _ :: value :: _ ->
            Option.value (int_of_string_opt value) ~default:0
        | _ -> 0
      in
      let path =
        match rest with
        | _ :: _ :: value :: _ -> value
        | _ -> "/"
      in
      Cxu_console.watch ~interval ~count ~path
  | _ :: (("theme" | "lang" | "git" | "explorer") as area) :: rest ->
      let exec, prefix =
        match area with
        | "theme" -> (Cxu_theme_common.exec, "cxu-theme")
        | "lang" -> (Cxu_lang_common.exec, "cxu-lang")
        | "git" -> (Cxu_git_common.exec, "cxu-git")
        | _ -> (Explorer_common.exec, "cxu-explorer")
      in
      let name, args =
        match rest with
        | [] -> (prefix, "")
        | sub :: args
          when List.mem sub
                 [
                   "list"; "show"; "use"; "install"; "remove";
                   "restore"; "mode"; "status"; "system";
                   "import"; "export"; "delete"; "help"; "t";
                   "changes"; "history"; "branches"; "stash";
                   "diff"; "stage"; "unstage"; "commit"; "fetch";
                   "pull"; "push"; "checkout"; "tree"; "search";
                   "open"; "new-file"; "new-folder"; "rename";
                   "delete"; "copy"; "move";
                 ] ->
            (prefix ^ "-" ^ sub, String.concat " " args)
        | _ -> (prefix, String.concat " " rest)
      in
      (match exec name args with
       | Ok lines -> List.iter print_endline lines
       | Error message ->
           prerr_endline message;
           exit 1)
  | _ :: command :: rest ->
      let name =
        if
          String.length command >= 4
          && String.sub command 0 4 = "cxu-"
        then command
        else "cxu-" ^ command
      in
      (match Cxu_common.exec name (String.concat " " rest) with
       | Ok lines ->
           List.iter print_endline lines
       | Error message ->
           prerr_endline message;
           exit 1)
  | _ ->
      List.iter print_endline Cxu_common.help_lines
