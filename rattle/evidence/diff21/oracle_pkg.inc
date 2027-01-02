let pkg_auth = function
  | Provider_packages.Api_key -> "api-key"
  | Provider_packages.Auth_token -> "auth-token"
  | Provider_packages.Access_token -> "access-token"
  | Provider_packages.Sigv4 -> "sigv4"

let pkg_run () =
  Printf.printf "pkg-table %d aliases %d all %d keyless %d\n"
    (List.length Provider_packages.table)
    (List.length Provider_packages.aliases)
    (List.length Provider_packages.all)
    (List.length Provider_packages.keyless_allowlist);
  List.iter
    (fun (name, (spec : Provider_packages.spec)) ->
      Printf.printf "pkg %s %s %s %s\n" (hex name) (hex spec.provider)
        (hex spec.api) (pkg_auth spec.auth))
    Provider_packages.table;
  List.iter
    (fun (name, target) ->
      Printf.printf "pkg-alias %s %s\n" (hex name) (hex target))
    Provider_packages.aliases;
  List.iter (fun name -> p "pkg-all" name) Provider_packages.all;
  List.iter (fun name -> p "pkg-keyless" name)
    Provider_packages.keyless_allowlist;
  List.iteri
    (fun i s ->
      Printf.printf "auth-of %d %s\n" i
        (pkg_auth (Provider_packages.auth_of_string s)))
    [ "auth-token"; "access-token"; "sigv4"; "api-key"; ""; "AUTH-TOKEN";
      "sigv4 " ];
  let specs =
    [ "@opencode/ai/providers/openai";
      "@opencode/ai/providers/openai-compatible-responses";
      "@opencode-ai/ai/providers/openai";
      "@opencode-ai/ai/providers/openai-compatible-responses";
      "@opencode/ai/providers/nope"; "@opencode/ai/"; "@opencode/ai";
      "@opencode-ai/ai/"; "@opencode-ai/ai"; ""; "openai";
      "@opencode/ai/providers/anthropic";
      "@opencode/ai/providers/google-vertex";
      "@opencode/ai/providers/google-vertex-messages";
      "@opencode/ai/providers/amazon-bedrock";
      "@opencode/ai/providers/azure/chat";
      "@opencode/ai/providers/azure";
      "@opencode/ai/providers/baseten/decisions";
      "@opencode/ai/providers/google/interactions";
      "@opencode/ai/providers/google/embeddings";
      "@opencode/ai/providers/openai-compatible/embeddings";
      "@opencode/ai/providers/openai-compatible";
      "@opencode/ai/providers/xai/videos";
      "@OPCODE/ai/providers/openai" ]
  in
  List.iteri
    (fun i s ->
      let got =
        match Provider_packages.get s with
        | None -> "-"
        | Some (spec : Provider_packages.spec) ->
            hex spec.provider ^ "/" ^ hex spec.api ^ "/"
            ^ pkg_auth spec.auth
      in
      Printf.printf
        "pkgq%d mem=%b get=%s pkgname=%s loadable=%b apikey=%b apikey-none=%b oauth=%s\n"
        i (Provider_packages.mem_all s) got
        (match Provider_packages.package_name s with
         | None -> "-"
         | Some n -> hex n)
        (Provider_packages.loadable s)
        (Provider_packages.uses_api_key_auth (Some s))
        (Provider_packages.uses_api_key_auth None)
        (hex (Provider_packages.oauth_token_key s)))
    specs;
  (* every table entry: loadable / api-key / oauth summary *)
  List.iter
    (fun (name, _) ->
      Printf.printf "pkgflags %s %b %b %s\n" (hex name)
        (Provider_packages.loadable name)
        (Provider_packages.uses_api_key_auth (Some name))
        (hex (Provider_packages.oauth_token_key name)))
    Provider_packages.table
