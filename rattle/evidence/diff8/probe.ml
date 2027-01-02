(* Slice 8 oracle probe: pin semantics before porting. *)
let hex s =
  String.concat ""
    (List.init (String.length s) (fun i -> Printf.sprintf "%02x" (Char.code s.[i])))

let () =
  (* tool_updates *)
  let d n desc = Tool_updates.define n desc (Json.String desc) in
  let show es =
    String.concat ","
      (List.map
         (fun (x : Tool_updates.definition) -> x.name ^ ":" ^ x.description)
         (Tool_updates.flatten_tools es))
  in
  let ns n ts = Tool_updates.namespace n ts in
  Printf.printf "fold dup-add %s\n"
    (show (Tool_updates.fold_tools [ d "a" "1"; d "b" "2" ] [ d "a" "3"; d "a" "4"; d "c" "5" ] []));
  Printf.printf "fold remove+add-same %s\n"
    (show (Tool_updates.fold_tools [ d "a" "1"; d "b" "2" ] [ d "a" "9" ] [ "a" ]));
  Printf.printf "fold remove-ns %s\n"
    (show (Tool_updates.fold_tools [ ns "n" [ d "x" "1" ]; d "b" "2" ] [] [ "n" ]));
  Printf.printf "fold replace-ns-with-def %s\n"
    (show (Tool_updates.fold_tools [ ns "n" [ d "x" "1" ] ] [ d "n" "9" ] []));
  Printf.printf "flatten dup %s\n"
    (show [ d "a" "1"; ns "n" [ d "b" "2"; ns "m" [ d "c" "3" ] ]; d "a" "4"; ns "n" [ d "b" "5" ] ]);
  Printf.printf "flatten empty-ns %s\n" (show [ ns "n" []; d "a" "1" ]);
  Printf.printf "withdrawn %s\n"
    (String.concat ","
       (Tool_updates.withdrawn_tools
          [ d "a" "1"; ns "n" [ d "x" "1"; d "y" "2" ]; d "a" "3" ]
          [ ns "n" [ d "x" "9" ]; d "b" "1" ]));
  (* event_logger *)
  let bus = Event_logger.create () in
  let log = ref [] in
  let l1 e = log := ("l1:" ^ e.Event_logger.type_) :: !log in
  let l2 e = log := ("l2:" ^ e.Event_logger.type_) :: !log in
  let un1 = Event_logger.listen bus l1 in
  let un1b = Event_logger.listen bus l1 in
  let _un2 = Event_logger.listen bus l2 in
  Event_logger.publish bus { Event_logger.type_ = "x"; data = Json.Null };
  Printf.printf "publish order %s\n" (String.concat "," (List.rev !log));
  log := [];
  un1 ();
  Event_logger.publish bus { Event_logger.type_ = "y"; data = Json.Null };
  Printf.printf "after unsub l1 (both copies?) %s\n" (String.concat "," (List.rev !log));
  un1b ();
  log := [];
  Event_logger.publish bus { Event_logger.type_ = "z"; data = Json.Null };
  Printf.printf "after unsub again %s\n" (String.concat "," (List.rev !log));
  List.iter
    (fun t ->
      Printf.printf "log_entry %s %s\n" t
        (match Event_logger.log_entry { Event_logger.type_ = t; data = Json.Number "1" } with
         | Some j -> Json.to_string j
         | None -> "none"))
    [ "agent.updated"; "session.updated"; ""; "AGENT.UPDATED" ];
  (* completions *)
  List.iter
    (fun s ->
      Printf.printf "normalize %S %s\n" s
        (match Completions.normalize s with Some x -> x | None -> "none"))
    [ "bash"; "sh"; "zsh"; "fish"; "powershell"; "pwsh"; "BASH"; ""; " bash" ];
  List.iter
    (fun s -> Printf.printf "invalid %s\n" (hex (Completions.invalid_message s)))
    [ "tcsh"; "a\"b"; "a\\b"; "a\nb"; "\001\127\128\255"; "" ];
  Printf.printf "missing %s\n" Completions.missing_message;
  List.iter
    (fun s ->
      match Completions.script s with
      | Some sc ->
          Printf.printf "script %s len %d md5 %s\n" s (String.length sc)
            (Digest.to_hex (Digest.string sc))
      | None -> Printf.printf "script %s none\n" s)
    [ "bash"; "sh"; "zsh"; "fish"; "powershell"; "pwsh"; "tcsh" ];
  (* provider_env *)
  List.iter
    (fun p ->
      Printf.printf "env %s %s\n" p
        (match Provider_env.known_env_names p with
         | Some ns -> String.concat "," ns
         | None -> "none"))
    [ "opencode"; "google"; "azure"; "cloudflare-workers-ai"; "unknown"; ""; "OpenAI" ];
  Printf.printf "env_names configured-empty %s\n"
    (String.concat "," (Provider_env.env_names ~configured:[] "openai"));
  Printf.printf "cred unknown %s\n"
    (String.concat "," (Provider_env.credential_env_names "unknown" [ "X" ]));
  let env = [ ("A", ""); ("B", "vb"); ("C", "vc") ] in
  let getenv n = List.assoc_opt n env in
  Printf.printf "lookup %s\n"
    (match Provider_env.lookup ~getenv [ "A"; "B"; "C" ] with
     | Some (n, v) -> n ^ "=" ^ v
     | None -> "none");
  Printf.printf "present %s\n"
    (String.concat "," (Provider_env.present_names ~getenv [ "A"; "B"; "D"; "B" ]));
  List.iter
    (fun s ->
      Printf.printf "configured_model %s\n"
        (match Provider_env.configured_model s with
         | Ok None -> "ok-none"
         | Ok (Some r) -> "ok " ^ Model_ref.to_string r
         | Error e -> "err " ^ e))
    [ None; Some "openai/gpt-5"; Some "bad"; Some "a/b#v"; Some "" ];
  Printf.printf "fields %s %s %s %s\n" Provider_env.config_model_field
    Provider_env.config_providers_field Provider_env.provider_env_field
    Provider_env.provider_settings_api_key_field;
  (* web_shell_snapshot *)
  Printf.printf "shell raw %d b64len %d md5 %s\n" Web_shell_snapshot.raw_length
    (String.length Web_shell_snapshot.gzip_base64)
    (Digest.to_hex (Digest.string Web_shell_snapshot.gzip_base64));
  (* push_crypto *)
  Printf.printf "context %s\n" Push_crypto.context;
  Printf.printf "spki %s\n" (hex Push_crypto.p256_spki);
  (* RFC 5869 case 1 *)
  let ikm = String.make 22 '\011' in
  let salt = Machine_link.hex_bytes "000102030405060708090a0b0c" in
  let info = Machine_link.hex_bytes "f0f1f2f3f4f5f6f7f8f9" in
  Printf.printf "hkdf rfc1 %s\n"
    (hex (Push_crypto.hkdf_sha256 ~ikm ~salt ~info 42));
  Printf.printf "hkdf len0 %S len1 %s len255 %d\n"
    (Push_crypto.hkdf_sha256 ~ikm ~salt ~info 0)
    (hex (Push_crypto.hkdf_sha256 ~ikm ~salt ~info 1))
    (String.length (Push_crypto.hkdf_sha256 ~ikm ~salt:"" ~info:"" 255));
  (try
     let _ = Push_crypto.hkdf_sha256 ~ikm ~salt ~info (255 * 32 + 1) in
     print_endline "hkdf huge ok"
   with e -> Printf.printf "hkdf huge exn %s\n" (Printexc.to_string e));
  let phone = "\004" ^ Machine_link.pattern 64 42 in
  let phone_b64 = Machine_link.base64_encode phone in
  let agree_case label mode key id =
    Machine_link.genpkey_mode := mode;
    Printf.printf "agree %s %s\n" label
      (match Push_crypto.agree ~phone_key:key ~id with
       | Some a -> a.Push_crypto.server_key ^ " " ^ a.Push_crypto.secret
       | None -> "none")
  in
  agree_case "ok" "FAKEDER" phone_b64 "dev1";
  agree_case "genfail" "fail" phone_b64 "dev1";
  agree_case "badspki" "BADSPKI" phone_b64 "dev1";
  agree_case "shortspki" "SHORTSPKI" phone_b64 "dev1";
  agree_case "derivefail" "FAILDERIVE" phone_b64 "dev1";
  agree_case "shortshared" "SHORTSHARED" phone_b64 "dev1";
  agree_case "badb64" "FAKEDER" "!!!" "dev1";
  agree_case "noncanon" "FAKEDER"
    (String.sub phone_b64 0 (String.length phone_b64 - 1)) "dev1";
  agree_case "shortphone" "FAKEDER"
    (Machine_link.base64_encode ("\004" ^ Machine_link.pattern 63 42)) "dev1";
  agree_case "badprefix" "FAKEDER"
    (Machine_link.base64_encode ("\003" ^ Machine_link.pattern 64 42)) "dev1";
  Machine_link.genpkey_mode := "FAKEDER";
  let secret = Machine_link.base64_encode (Machine_link.pattern 32 9) in
  let nonce = Machine_link.pattern 12 3 in
  List.iter
    (fun (label, sec, id, pt) ->
      Printf.printf "seal %s %s\n" label
        (match Push_crypto.seal ~nonce ~secret:sec ~id pt with
         | Some s -> s
         | None -> "none"))
    [ ("ok", secret, "dev1", "hello"); ("empty", secret, "dev1", "");
      ("badsecret", "!!!", "dev1", "x");
      ("shortkey", Machine_link.base64_encode "short", "dev1", "x") ];
  let sealed =
    match Push_crypto.seal ~nonce ~secret ~id:"dev1" "hello world" with
    | Some s -> s
    | None -> ""
  in
  List.iter
    (fun (label, sec, id, s) ->
      Printf.printf "open %s %s\n" label
        (match Push_crypto.open_sealed ~secret:sec ~id s with
         | Some p -> hex p
         | None -> "none"))
    [ ("ok", secret, "dev1", sealed); ("wrongid", secret, "dev2", sealed);
      ("badb64", secret, "dev1", "!!!");
      ("short", secret, "dev1", Machine_link.base64_encode "tiny");
      ("badsecret", "!!!", "dev1", sealed) ];
  Printf.printf "seal random-nonce %s\n"
    (match Push_crypto.seal ~secret ~id:"dev1" "hi" with
     | Some s -> s
     | None -> "none")
