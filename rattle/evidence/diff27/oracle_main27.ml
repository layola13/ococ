(* Slice 27 semantic probe: identity_wire / jsonc_edit /
   config_update / tui_util width-ansi-path segment.
   Prints hex so non-UTF8 / ANSI bytes are exact. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let po l = function None -> p l "<none>" | Some s -> p l s
let pj l j = p l (Json.to_string j)

let parse s =
  match Json.parse s with Ok j -> j | Error e -> failwith (Json.error_to_string e)

(* ---------- jsonc_edit ---------- *)
let je label text path value =
  po label (Jsonc_edit.modify text path value)

let jr label text path = po label (Jsonc_edit.remove text path)

let () =
  je "je01" "{}" [ "a" ] (Json.Number "1");
  je "je02" "{ /* c */ }" [ "a" ] (Json.String "x");
  je "je03" "{\n  \"a\": 1\n}\n" [ "b" ] (Json.Bool true);
  je "je04" "{\n  \"a\": 1,\n}\n" [ "b" ] Json.Null;
  je "je05" "{\"a\":1,\"a\":2}" [ "a" ] (Json.Number "9");
  je "je06" "{\"a\":{\"b\":1}}" [ "a"; "c" ] (Json.Array [ Json.Number "1"; Json.Object [ ("x", Json.Bool false) ] ]);
  je "je07" "{\"a\":5}" [ "a"; "b"; "c" ] (Json.String "v");
  je "je08" "{}" [ "a"; "b" ] (Json.Object []);
  je "je09" "{\"z\":0}" [ "a"; "b" ] (Json.Array []);
  je "je10" "{\"z\":0,}" [ "a"; "b" ] (Json.Number "3");
  je "je11" "[1,2]" [ "a" ] (Json.Number "1");
  je "je12" "" [ "a" ] (Json.Number "1");
  je "je13" "not json" [ "a" ] (Json.Number "1");
  je "je14" "{\"a\":1}" [] (Json.Number "1");
  je "je15" "// hi\n{\"a\": /* mid */ 1} // tail" [ "a" ] (Json.String "s");
  je "je16" "{\"a\\nb\":1}" [ "a\nb" ] (Json.Number "2");
  je "je17" "{\"a\\\\b\":1}" [ "a\\b" ] (Json.Number "2");
  je "je18" "{\"\\u0061\":1}" [ "a" ] (Json.Number "2");
  je "je19" "{\"a\":[1,{\"b\":2}],\"c\":3}" [ "c" ] (Json.Number "4");
  je "je20" "{\"a\":\"}not end\",\"b\":1}" [ "b" ] (Json.Number "2");
  je "je21" "{\"a\":1" [ "b" ] (Json.Number "2");
  je "je22" "{\"a\" 1}" [ "a" ] (Json.Number "2");
  je "je23" "{a:1}" [ "a" ] (Json.Number "2");
  je "je24" "{\"a\":1,}" [ "a" ] (Json.Object [ ("k", Json.Array [ Json.Array [] ]) ]);
  je "je25" "  {\"a\":1}  " [ "b" ] (Json.Number "2");
  je "je26" "{\"a\":{\"b\":{\"c\":1}}}" [ "a"; "b"; "d" ] (Json.String "deep");
  je "je27" "{\"a\":[{\"b\":1}]}" [ "a"; "b" ] (Json.Number "2");
  jr "jr01" "{\n  \"a\": 1,\n  \"b\": 2\n}\n" [ "a" ];
  jr "jr02" "{\n  \"a\": 1,\n  \"b\": 2\n}\n" [ "b" ];
  jr "jr03" "{\"a\":1,\"b\":2}" [ "a" ];
  jr "jr04" "{\"a\":1,\"b\":2}" [ "b" ];
  jr "jr05" "{\"a\":1}" [ "a" ];
  jr "jr06" "{\n  \"a\": 1\n}\n" [ "a" ];
  jr "jr07" "{\"a\":1,\"a\":2,\"b\":3}" [ "a" ];
  jr "jr08" "{\"a\":1}" [ "zz" ];
  jr "jr09" "[1]" [ "a" ];
  jr "jr10" "{\"a\":5}" [ "a"; "b" ];
  jr "jr11" "{\"a\":{\"b\":1,\"c\":2}}" [ "a"; "b" ];
  jr "jr12" "{\"a\":1} " [];
  jr "jr13" "{\n  // keep\n  \"a\": 1,\n  \"b\": 2\n}" [ "a" ];
  jr "jr14" "{\"a\":1,\"b\":2,}" [ "b" ];
  jr "jr15" "{\"a\":1,\"b\":2,}" [ "a" ];
  jr "jr16" "not json" [ "a" ];
  jr "jr17" "{\"a\":1,\"b\":2} garbage" [ "a" ];
  jr "jr18" "{\r\n  \"a\": 1,\r\n  \"b\": 2\r\n}" [ "a" ];
  jr "jr19" "{\"a\" : 1 , \"b\" : 2}" [ "a" ];
  jr "jr20" "{\"a\":[1,2],\"b\":3}" [ "a" ]

(* ---------- config_update pure ---------- *)
let cu label text patch =
  match Config_update.apply_patch text (parse patch) with
  | Ok s -> p label s
  | Error e -> p label ("ERR:" ^ e)

let ce label text path value =
  match Config_update.edit text path value with
  | Ok s -> p label s
  | Error e -> p label ("ERR:" ^ e)

let () =
  ce "ce01" "[1]" [ "a"; "b" ] (Some (Json.String "v"));
  ce "ce02" "[1]" [ "a" ] None;
  ce "ce03" "{bad" [ "a" ] (Some (Json.Number "1"));
  ce "ce04" "\"str\"" [] (Some (Json.Number "1"));
  ce "ce05" "null" [ "a" ] (Some (Json.Object [ ("x", Json.Number "1") ]));
  cu "cu01" "{}" "{\"shell\":\"/bin/zsh\"}";
  cu "cu02" "{\"shell\":\"/bin/sh\",\"x\":1}" "{\"shell\":null}";
  cu "cu03" "{}" "{\"shell\":null}";
  cu "cu04" "{}" "{\"agents\":{\"build\":{\"model\":\"p/m\"}}}";
  cu "cu05" "{\"agents\":{\"build\":{\"model\":\"p/m\",\"variant\":\"v\"}}}"
    "{\"agents\":{\"build\":{\"model\":null}}}";
  cu "cu06" "{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"ov\",\"keep\":1}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m#fast\"}}}";
  cu "cu07" "{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"ov\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m\"}}}";
  cu "cu08" "{\"mode\":{\"build\":{\"model\":\"old\"}},\"agent\":{\"build\":{\"model\":\"old2\",\"variant\":\"v2\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m#\"}}}";
  cu "cu09" "{\"mode\":{\"build\":{\"model\":\"old\"}},\"agent\":{\"build\":{\"model\":\"old2\"}}}"
    "{\"agents\":{\"build\":{\"model\":null}}}";
  cu "cu10" "{\"small_model\":\"p/small\"}" "{\"agents\":{\"title\":{\"model\":null}}}";
  cu "cu11" "{\"small_model\":\"p/small\",\"agent\":{\"title\":{\"model\":\"old\"}}}"
    "{\"agents\":{\"title\":{\"model\":null}}}";
  cu "cu12" "{\"agents\":{\"title\":{}},\"small_model\":\"p/small\"}"
    "{\"agents\":{\"title\":{\"model\":null}}}";
  cu "cu13" "{\"agents\":{\"build\":{}},\"agent\":{\"build\":{\"model\":\"old\"}}}"
    "{\"agents\":{\"build\":{\"model\":null}}}";
  cu "cu14" "{}" "{\"experimental\":{\"mcp_apps\":true,\"env_secrets\":false}}";
  cu "cu15" "{\"experimental\":{\"mcp_apps\":true,\"other\":1}}"
    "{\"experimental\":{\"mcp_apps\":null}}";
  cu "cu16" "{}" "{\"agents\":{\"a\":{\"model\":42},\"b\":{\"other\":1},\"c\":\"x\"}}";
  cu "cu17" "{bad json" "{\"shell\":\"x\"}";
  cu "cu18" "[1,2]" "{\"shell\":\"x\"}";
  cu "cu19" "[1,2]" "{\"agents\":{\"a\":{\"model\":null}}}";
  cu "cu20" "{\"agents\":{\"a\":{\"model\":\"m\"},\"a\":{\"model\":\"m2\"}}}"
    "{\"agents\":{\"a\":{\"model\":null}}}";
  cu "cu21" "{\"shell\":\"a\",\"shell\":\"b\"}" "{\"shell\":null}";
  cu "cu22" "{}" "{\"shell\":\"a\",\"shell\":\"b\"}";
  cu "cu23" "{\"agent\":{\"build\":{\"variant\":\"v\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m\"}}}";
  cu "cu24" "{\"agents\":{\"build\":{\"model\":\"m\",\"keep\":true}}}"
    "{\"agents\":{\"build\":{\"model\":null}}}";
  cu "cu25" "{}" "{\"experimental\":\"x\",\"shell\":\"s\"}";
  cu "cu26" "{}" "[]";
  cu "cu27" "{\"mode\":{\"build\":\"notobj\"},\"agent\":{\"build\":{\"model\":\"old\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m#v\"}}}";
  cu "cu28" "{\"agents\":{\"build\":\"notobj\"},\"agent\":{\"build\":{\"model\":\"old\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m\"}}}"

(* config_update.update FS *)
let read_all path =
  let ic = open_in_bin path in
  let s = really_input_string ic (in_channel_length ic) in
  close_in ic; s

let write_all path s =
  let oc = open_out_bin path in
  output_string oc s; close_out oc

let () =
  let dir = "/tmp/xhj_rattle27_probe_cfg" in
  ignore (Sys.command ("rm -rf " ^ dir));
  (match Config_update.update ~directory:dir (parse "{\"shell\":\"s1\"}") with
   | Ok f -> p "upd01" f; p "upd01c" (read_all f)
   | Error e -> p "upd01" ("ERR:" ^ e));
  write_all (dir ^ "/opencode.json") "{\"shell\":\"json\"}\n";
  (match Config_update.update ~directory:dir (parse "{\"shell\":\"s2\"}") with
   | Ok f -> p "upd02" f; p "upd02c" (read_all (dir ^ "/opencode.jsonc"));
       p "upd02j" (read_all (dir ^ "/opencode.json"))
   | Error e -> p "upd02" ("ERR:" ^ e));
  ignore (Sys.command ("rm " ^ dir ^ "/opencode.jsonc"));
  (match Config_update.update ~directory:dir (parse "{\"shell\":null}") with
   | Ok f -> p "upd03" f; p "upd03c" (read_all f)
   | Error e -> p "upd03" ("ERR:" ^ e));
  ignore (Sys.command ("mkdir -p " ^ dir ^ "/opencode.jsonc"));
  (match Config_update.update ~directory:dir (parse "{\"shell\":\"s3\"}") with
   | Ok f -> p "upd04" f; p "upd04c" (read_all f)
   | Error e -> p "upd04" ("ERR:" ^ e))

(* ---------- identity_wire ---------- *)
let oidc_json name =
  Printf.sprintf
    "{\"type\":\"oidc\",\"name\":\"%s\",\"issuer\":\"https://iss.example/\",\"client_id\":\"cid\",\"scope\":\"openid email\",\"token\":\"id\",\"callback_port\":8400}"
    name

let entry ?identities ?providers () : Config.t = { identities; providers }

let prov ?name ?identity () : Config.provider = { name; identity }

let show_info = function
  | Identity.Oidc o ->
      Printf.sprintf "oidc:%s|%s|%s|%s|%s|%s|%s" o.name o.issuer o.client_id
        (Option.value o.client_secret ~default:"-")
        (Option.value o.scope ~default:"-")
        (match o.token with Some Identity.Id -> "id" | Some Access -> "access" | None -> "-")
        (match o.callback_port with Some n -> string_of_int n | None -> "-")
  | Identity.Command c ->
      "cmd:" ^ c.command_name ^ ":" ^ String.concat "," c.argv

let () =
  let entries =
    [
      entry
        ~identities:
          [
            ("idp", parse (oidc_json "IdP"));
            ("bad", parse "{\"type\":\"oidc\",\"name\":\"X\"}");
            ("cmd", parse "{\"type\":\"command\",\"name\":\"Cmd\",\"command\":[\"get\",\"--flag\"]}");
            ("cmd2", parse "{\"type\":\"command\",\"name\":\"C2\",\"command\":[\"a\",1]}");
            ("dup", parse (oidc_json "First"));
            ("dup", parse (oidc_json "Second"));
          ]
        ~providers:
          [
            ("p1", prov ~name:"Prov One" ~identity:"idp" ());
            ("p2", prov ~identity:"cmd" ());
            ("p3", prov ~name:"Plain" ());
            ("p4", prov ~identity:"ghost" ());
          ]
        ();
      entry
        ~identities:[ ("idp", parse (oidc_json "IdP2")); ("bad", parse (oidc_json "NowGood")) ]
        ~providers:[ ("p1", prov ~identity:"idp" ()); ("p3", prov ~identity:"cmd" ()) ]
        ();
      entry ();
    ]
  in
  List.iter
    (fun (id, info) -> p ("cfg-" ^ id) (show_info info))
    (Identity_wire.configured entries);
  List.iter
    (fun (id, (identity, name)) ->
      p ("prv-" ^ id) (identity ^ "|" ^ Option.value name ~default:"-"))
    (Identity_wire.providers entries);
  (* shared_groups + status_of *)
  let groups = Identity_wire.shared_groups ~entries ~provider_id:"p1" in
  pi "grp-n" (List.length groups);
  List.iter
    (fun (g : Auth_models.shared_group) ->
      p "grp-name" g.identity_name;
      p "grp-int" g.shared_integration_id;
      let cred md =
        Credential.OAuth
          { method_id = "oidc"; refresh = "r"; access = "a"; expires = 0; metadata = md }
      in
      let show label c =
        match g.status_of c with
        | None -> p label "<none>"
        | Some s -> p label (s.message ^ "|" ^ Option.value s.url ~default:"-")
      in
      show "grp-st-none" (cred (Some [ ("issuer", Json.String "https://iss.example"); ("client_id", Json.String "cid"); ("idToken", Json.String "x.y.z") ]));
      show "grp-st-noid" (cred (Some [ ("issuer", Json.String "https://iss.example/"); ("client_id", Json.String "cid") ]));
      show "grp-st-rej" (cred (Some [ ("issuer", Json.String "https://iss.example"); ("client_id", Json.String "cid"); ("rejected", Json.Bool true); ("idToken", Json.String "x.y.z") ]));
      show "grp-st-other" (cred (Some [ ("issuer", Json.String "https://other"); ("client_id", Json.String "cid") ]));
      show "grp-st-key" (Credential.Key { key = "k"; metadata = None }))
    groups;
  pi "grp-p2" (List.length (Identity_wire.shared_groups ~entries ~provider_id:"p2"));
  pi "grp-p4" (List.length (Identity_wire.shared_groups ~entries ~provider_id:"p4"));
  pi "grp-zz" (List.length (Identity_wire.shared_groups ~entries ~provider_id:"zz"));
  (* sign_in_method *)
  (match Identity_wire.sign_in_method ~id:"idp"
           { Identity.name = "IdP"; issuer = "i"; client_id = "c";
             client_secret = None; scope = None; token = None;
             callback_port = None; redirect_uri = None } with
   | Auth_login.OAuth_method m -> p "sim" (m.id ^ "|" ^ m.label ^ "|" ^ (match m.form with None -> "-" | Some _ -> "form"))
   | _ -> p "sim" "other");
  (* register_connect *)
  let show_method = function
    | Auth_login.Key_method m -> "key:" ^ Option.value m.label ~default:"-"
    | Auth_login.OAuth_method m -> "oauth:" ^ m.id ^ ":" ^ m.label
    | Auth_login.Command_method m -> "cmd:" ^ m.id ^ ":" ^ m.label ^ ":" ^ String.concat "," m.command
    | Auth_login.External_method m -> "ext:" ^ m.id ^ ":" ^ m.label
    | Auth_login.Env_method m -> "env:" ^ String.concat "," m.names
  in
  let show_conn = function
    | Auth_models.Credential_connection c ->
        "cred:" ^ c.id ^ "|" ^ c.label ^ "|" ^ c.method_name ^ "|"
        ^ (match c.status with None -> "-" | Some s -> s.message)
        ^ "|" ^ Option.value c.identity ~default:"-"
    | Auth_models.Env_connection c -> "env:" ^ c.name
  in
  let item id name : Connect.integration =
    {
      id; name; metadata_source = Some "src";
      methods = [ Auth_login.Key_method { label = Some "Key"; form = None } ];
      connections = [ Auth_models.Env_connection { name = "ENV1"; status = None } ];
      experimental_status = Some { Auth_models.message = "old"; url = Some "u" };
    }
  in
  let integrations = [ item "p1" "Orig1"; item "p2" "Orig2"; item "p3" "Orig3"; item "p4" "Orig4"; item "zz" "OrigZ" ] in
  let jwt =
    (* header.payload.sig, payload {"email":"a@b.c"} base64url *)
    "e30.eyJlbWFpbCI6ImFAYi5jIn0.sig"
  in
  let saved_cred =
    Credential.OAuth
      { method_id = "oidc"; refresh = "r"; access = "a"; expires = 0;
        metadata = Some [ ("issuer", Json.String "https://iss.example"); ("client_id", Json.String "cid"); ("idToken", Json.String jwt) ] }
  in
  let run_reg label ~required ~credentials ~credential_entries =
    List.iter
      (fun (it : Connect.integration) ->
        p (label ^ "-" ^ it.id)
          (it.name ^ "||" ^ String.concat ";" (List.map show_method it.methods)
           ^ "||" ^ String.concat ";" (List.map show_conn it.connections)
           ^ "||" ^ (match it.experimental_status with None -> "-" | Some s -> s.message ^ "|" ^ Option.value s.url ~default:"-")))
      (Identity_wire.register_connect ~entries ~required ~credentials
         ~credential_entries integrations)
  in
  run_reg "reg1" ~required:true ~credentials:(fun _ -> None)
    ~credential_entries:(fun _ -> []);
  run_reg "reg2" ~required:true
    ~credentials:(fun id -> if id = "identity:idp" then Some saved_cred else None)
    ~credential_entries:(fun _ -> []);
  run_reg "reg3" ~required:false ~credentials:(fun _ -> Some saved_cred)
    ~credential_entries:(fun id ->
      if id = "identity:idp" then
        [
          { Credential.id = "e1"; integration_id = id; label = "L1"; active = false;
            value = Credential.Key { key = "k"; metadata = None } };
          { Credential.id = "e2"; integration_id = id; label = "L2"; active = true;
            value = saved_cred };
        ]
      else []);
  (* provider_headers + service *)
  let saves = ref [] in
  let svc =
    Identity_wire.service () ~entries
      ~credentials:(fun _ -> Some saved_cred)
      ~save:(fun id v -> saves := (id, Credential.method_name v) :: !saves)
  in
  let show_headers label = function
    | Ok hs -> p label (String.concat ";" (List.map (fun (k, v) -> k ^ "=" ^ v) hs))
    | Error e -> p label ("ERR:" ^ Identity.error_message e)
  in
  show_headers "ph1"
    (Identity_wire.provider_headers svc ~identity:"idp"
       ~headers:(Some [ ("X-A", "v {identity:idp}"); ("Authorization", "old") ]));
  show_headers "ph2"
    (Identity_wire.provider_headers svc ~identity:"idp"
       ~headers:(Some [ ("authorization", "old"); ("X-B", "plain") ]));
  show_headers "ph3" (Identity_wire.provider_headers svc ~identity:"idp" ~headers:None);
  show_headers "ph4" (Identity_wire.provider_headers svc ~identity:"ghost" ~headers:None);
  List.iter (fun (id, m) -> p "save" (id ^ "|" ^ m)) (List.rev !saves);
  (* mcp *)
  let mk_remote url oauth identity : Mcp.server_config =
    Mcp.Remote { Mcp.url; oauth; identity }
  in
  let show_reg label name server =
    po (label ^ "-cred") (Identity_wire.mcp_credentials_integration ~name server);
    match Identity_wire.mcp_registration ~entries ~name server with
    | None -> p (label ^ "-reg") "<none>"
    | Some r ->
        p (label ^ "-reg")
          (r.integration_id ^ "|" ^ show_method r.method_ ^ "|"
           ^ Option.value r.identity ~default:"-")
  in
  show_reg "mcp1" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_default (Some "idp"));
  show_reg "mcp2" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_default (Some "cmd"));
  show_reg "mcp3" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_default (Some "ghost"));
  show_reg "mcp4" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_default None);
  show_reg "mcp5" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_disabled None);
  show_reg "mcp6" "srv" (mk_remote "https://m.example/mcp" Mcp.Oauth_disabled (Some "idp"));
  show_reg "mcp7" "srv" (Mcp.Local { command = [ "run" ] })

(* ---------- tui_util segment ---------- *)
let () =
  let widths =
    [ ""; "hello"; "\228\189\160\229\165\189"; "a\228\189\160b";
      "\027[31mred\027[0m"; "\027]8;;http://x\007link\027]8;;\007";
      "\240\159\145\141\240\159\143\191"; (* thumb + skin tone *)
      "\240\159\145\168\226\128\141\240\159\145\169"; (* ZWJ family *)
      "1\239\184\143\226\131\163"; (* keycap *)
      "\226\157\164\239\184\143"; (* heart + VS16 *)
      "a\239\184\143"; (* a + VS16 *)
      "\240\159\135\186\240\159\135\184"; (* flag US *)
      "\240\159\135\186"; (* single RI *)
      "\255\254"; "a\tb"; "\226\128\141"; "\226\128\140";
      "\204\129"; (* combining acute *)
      "\227\130\162"; (* katakana a *)
      "\225\132\128"; (* hangul choseong *)
      "\225\133\161"; (* jungseong *)
      "\226\134\169"; (* U+29C9 *)
      "\027[31"; "\027]unterminated"; "\027x"; "caf\195\169" ]
  in
  List.iteri (fun i s -> pi (Printf.sprintf "tw%02d" i) (Tui_util.string_width s)) widths;
  List.iteri (fun i s -> p (Printf.sprintf "ta%02d" i) (Tui_util.strip_ansi s)) widths;
  List.iter
    (fun cp -> pi (Printf.sprintf "cpw-%x" cp) (Tui_util.cp_width cp))
    [ 0; 9; 31; 32; 0x300; 0x301; 0x1100; 0x115F; 0x1160; 0x11FF; 0x200C; 0x200D;
      0x29C9; 0x4E00; 0x9FFF; 0xA000; 0xFF01; 0x1F600; 0x7F; 0xAD; 0xFFFD ];
  p "tc1" (Tui_util.titlecase "hello world-foo_bar 2fast x");
  p "tc2" (Tui_util.titlecase "");
  p "tc3" (Tui_util.titlecase "\195\169tude na\195\175ve");
  List.iter
    (fun n -> p "ln" (Tui_util.locale_number n))
    [ 0.; 5.; 999.; 1000.; 1500.; 999949.; 999950.; 1234567.; 2.5; -3.; 1e20; 0.1 ];
  let takes =
    [ ("hello world", 5); ("hello", 5); ("hello", 0); ("hello", -1);
      ("\228\189\160\229\165\189\228\184\150\231\149\140", 5);
      ("\027[31mhello world\027[0m", 5);
      ("\027[31mhi\027[0m", 5);
      ("ab\240\159\145\141\240\159\143\191cd", 3);
      ("abcdef", 3) ]
  in
  List.iteri (fun i (s, w) -> p (Printf.sprintf "tk%02d" i) (Tui_util.take_width s w)) takes;
  List.iteri (fun i (s, w) -> p (Printf.sprintf "te%02d" i) (Tui_util.take_end_width s w)) takes;
  List.iteri
    (fun i (s, w) -> p (Printf.sprintf "tb%02d" i) (Tui_util.truncate_basename s w))
    [ ("verylongfilename.txt", 10); ("a.txt", 10); (".hiddenlongname", 8);
      ("noextlongname", 6); ("x.tar.gz", 5); ("longname.verylongext", 8);
      ("ab", 1); ("abcdef", 0); ("\228\189\160\229\165\189.txt", 6) ];
  List.iteri
    (fun i (s, w) -> p (Printf.sprintf "tf%02d" i) (Tui_util.truncate_file_path s w))
    [ ("/home/user/projects/opencode/src/main.ml", 38);
      ("/home/user/projects/opencode/src/main.ml", 20);
      ("/a/b/c", 38); ("relative/path/to/file.txt", 15);
      ("C:\\Users\\name\\projects\\file.txt", 20);
      ("\\\\server\\share\\dir\\file.txt", 20);
      ("//server/share/dir/file.txt", 20);
      ("/verylongsinglecomponentname", 10);
      ("file.txt", 4); ("/a/verylongbasenameindeed.txt", 15);
      ("a\\b\\c\\d.txt", 10); ("/x/y/z", 3); ("/x/y/z", 0) ];
  List.iteri
    (fun i (w, s) ->
      p (Printf.sprintf "wr%02d" i)
        (String.concat ","
           (List.map (fun (a, b) -> Printf.sprintf "%d-%d" a b)
              (Tui_util.wrap_rows w s))))
    [ (5, "hello world foo"); (5, "helloworld"); (5, "hi\nthere you");
      (1, "ab cd"); (10, ""); (10, "\n"); (3, "a b c d");
      (4, "\228\189\160\229\165\189\228\184\150\231\149\140x");
      (5, "hello  world"); (0, "abc"); (5, "hello\n") ];
  List.iteri
    (fun i (w, s, c) ->
      let r, col = Tui_util.wrap_cursor w s c in
      p (Printf.sprintf "wc%02d" i) (Printf.sprintf "%d,%d" r col))
    [ (5, "hello world", 0); (5, "hello world", 5); (5, "hello world", 6);
      (5, "hello world", 11); (5, "hello", 5); (5, "hi\nthere", 3);
      (5, "hi\nthere", 99); (5, "hi", -1) ];
  List.iteri
    (fun i (s, w) -> p (Printf.sprintf "twd%02d" i) (Tui_util.truncate_width s w))
    [ ("hello world", 5); ("hello", 5); ("hello", 1); ("hello", 0);
      ("\228\189\160\229\165\189\228\184\150", 4) ];
  List.iteri
    (fun i (s, w) -> p (Printf.sprintf "tm%02d" i) (Tui_util.truncate_middle s w))
    [ ("abcdefghij", 5); ("abc", 5); ("abcdef", 1); ("abcdef", 2);
      ("abcdef", 0); ("\228\189\160\229\165\189\228\184\150\231\149\140", 3) ];
  (* path *)
  List.iteri
    (fun i s -> pb (Printf.sprintf "wp%02d" i) (Tui_util.windows_path s))
    [ "C:\\x"; "c:/x"; "\\\\srv\\share"; "/unix"; "C:x"; "ab:\\x"; "" ];
  let fp label ?home ?forward_slashes ~base input =
    p label (Tui_util.format_path ?home ?forward_slashes ~base input)
  in
  fp "fp01" ~base:"/home/u/proj" (Some "src/main.ml");
  fp "fp02" ~base:"/home/u/proj" (Some "/home/u/proj/src/main.ml");
  fp "fp03" ~base:"/home/u/proj" (Some "/home/u/other/x");
  fp "fp04" ~home:"/home/u" ~base:"/home/u/proj" (Some "/home/u/other/x");
  fp "fp05" ~home:"/home/u" ~base:"/home/u/proj" (Some "/etc/passwd");
  fp "fp06" ~base:"/home/u/proj" (Some "/home/u/proj");
  fp "fp07" ~base:"/home/u/proj" None;
  fp "fp08" ~base:"/home/u/proj" (Some "");
  fp "fp09" ~base:"C:\\Users\\u\\proj" (Some "src\\main.ml");
  fp "fp10" ~base:"C:\\Users\\u\\proj" (Some "D:\\other\\x");
  fp "fp11" ~forward_slashes:true ~base:"C:\\Users\\u\\proj" (Some "src\\main.ml");
  fp "fp12" ~base:"/home/u/proj" (Some "C:\\win\\path");
  fp "fp13" ~forward_slashes:true ~base:"/home/u/proj" (Some "C:\\win\\path");
  fp "fp14" ~base:"/a/b/c" (Some "../d/./e/../f");
  fp "fp15" ~home:"/home/u" ~base:"/home/u/proj" (Some "/home/u");
  fp "fp16" ~home:"/home/u" ~base:"/x" (Some "/home/u2/x");
  p "ah1" (Tui_util.abbreviate_home ~home:"" "/x/y");
  p "ah2" (Tui_util.abbreviate_home ~home:"C:\\Users\\u" "C:\\Users\\u\\docs\\a");
  p "ah3" (Tui_util.abbreviate_home ~home:"C:\\Users\\u" "D:\\Users\\u\\docs")

(* ---- extras beyond probe ---- *)
let () =
  (* jsonc scanner counterexamples *)
  je "jx01" "{\"a\":[1,2},\"b\":3}" [ "b" ] (Json.Number "4");
  je "jx02" "{\"a\":/* } */1,\"b\":2}" [ "b" ] (Json.Number "3");
  je "jx03" "{\"a\":1//x\n,\"b\":2}" [ "b" ] (Json.Number "3");
  je "jx04" "{\"a\":}" [ "a" ] (Json.Number "1");
  je "jx05" "{\"a\":}" [ "b" ] (Json.Number "1");
  jr "jx06" "{\"a\":}" [ "a" ];
  je "jx07" "{\"a\":1,}" [ "a"; "b" ] (Json.Number "2");
  je "jx08" "{}" [ "a"; "b"; "c" ] (Json.Array [ Json.Object [] ]);
  jr "jx09" "{\"a\":{\"b\":1},\"c\":2}" [ "a"; "b" ];
  jr "jx10" "{\"a\":1,\"b\":2}" [ "a"; "b" ];
  (* config_update extras *)
  cu "cx01" "{\"agents\":{\"build\":{\"model\":\"p/m#v\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"q/n#w\"}}}";
  cu "cx02" "{\"agent\":{\"build\":{\"model\":\"old\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"#onlyvariant\"}}}";
  cu "cx03" "{\"agent\":{\"build\":{\"model\":\"old\",\"variant\":\"v\"}}}"
    "{\"agents\":{\"build\":{\"model\":\"p/m#a#b\"}}}";
  cu "cx04" "{\"small_model\":42}" "{\"agents\":{\"title\":{\"model\":null}}}";
  cu "cx05" "{}" "{\"shell\":\"s\",\"agents\":{\"a\":{\"model\":\"m\"}},\"experimental\":{\"env_secrets\":true}}";
  cu "cx06" "{\"experimental\":{}}" "{\"experimental\":{\"mcp_apps\":null,\"env_secrets\":null}}";
  (* update: directory is a file *)
  let fdir = "/tmp/xhj_rattle27_cfgfile" in
  ignore (Sys.command ("rm -rf " ^ fdir));
  write_all fdir "x";
  (match Config_update.update ~directory:fdir (parse "{\"shell\":\"s\"}") with
   | Ok f -> p "upd05" f
   | Error e -> p "upd05" ("ERR:" ^ e));
  (* update: nested fresh directory *)
  let ndir = "/tmp/xhj_rattle27_nested/a/b" in
  ignore (Sys.command "rm -rf /tmp/xhj_rattle27_nested");
  (match Config_update.update ~directory:ndir (parse "{\"shell\":\"s\"}") with
   | Ok f -> p "upd06" f; p "upd06c" (read_all f)
   | Error e -> p "upd06" ("ERR:" ^ e));
  (* update: malformed existing candidate *)
  let mdir = "/tmp/xhj_rattle27_malformed" in
  ignore (Sys.command ("rm -rf " ^ mdir ^ " && mkdir -p " ^ mdir));
  write_all (mdir ^ "/opencode.jsonc") "{bad";
  (match Config_update.update ~directory:mdir (parse "{\"shell\":\"s\"}") with
   | Ok f -> p "upd07" f
   | Error e -> p "upd07" ("ERR:" ^ e));
  p "upd07c" (read_all (mdir ^ "/opencode.jsonc"));
  (* identity extras *)
  let show_info2 label j =
    match Identity.info_of_json (parse j) with
    | None -> p label "<none>"
    | Some info -> p label (show_info info)
  in
  show_info2 "ii01" "{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"token\":\"bogus\",\"callback_port\":0}";
  show_info2 "ii02" "{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"token\":\"access\",\"callback_port\":65536,\"client_secret\":\"sec\",\"redirect_uri\":\"http://localhost/cb\"}";
  show_info2 "ii03" "{\"type\":\"oidc\",\"name\":\"N\",\"issuer\":\"I\",\"client_id\":\"C\",\"callback_port\":8400.9}";
  show_info2 "ii04" "{\"type\":\"command\",\"name\":\"N\",\"command\":[]}";
  show_info2 "ii05" "{\"type\":\"command\",\"command\":[\"a\"]}";
  show_info2 "ii06" "{\"type\":\"other\",\"name\":\"N\"}";
  show_info2 "ii07" "[]";
  show_info2 "ii08" "{\"type\":\"oidc\",\"type\":\"command\",\"name\":\"N\",\"command\":[\"a\"]}";
  List.iteri
    (fun i hs ->
      p (Printf.sprintf "ref%d" i)
        (String.concat "," (Identity.referenced hs));
      p (Printf.sprintf "fil%d" i)
        (Identity.fill_value [ ("a", "TA"); ("b", "TB") ]
           (match hs with (_, v) :: _ -> v | [] -> "")))
    [
      [ ("X", "{identity:a} and {identity:b} and {identity:a}") ];
      [ ("X", "{identity:} {identity:a") ];
      [ ("X", "{{identity:a}}") ];
      [ ("X", "no refs"); ("Y", "{identity:b}") ];
      [ ("X", "{identity:a}{identity:b}") ];
    ];
  p "err1" (Identity.error_message (Identity.Sign_in_required { identity = "i"; name = "N"; reason = Some "Expired" }));
  p "err2" (Identity.error_message (Identity.Sign_in_required { identity = "i"; name = "N"; reason = None }));
  p "err3" (Identity.error_message (Identity.Token_error { identity = "i"; name = "N"; detail = "boom" }));
  (* tui extras *)
  List.iter
    (fun n -> p "lnx" (Tui_util.locale_number n))
    [ -0.0; -1e20; 999.95; 0.00001; 123456789012.0; 1.0 /. 0.0; -1.0 /. 0.0;
      0.0 /. 0.0; -4611686018427387904.0; -1e19; 999999.5; 1000000.0; -1500.0; 3.14159265358979 ];
  List.iteri
    (fun i (s, w) -> p (Printf.sprintf "tkx%d" i) (Tui_util.take_width s w))
    [ ("\027[31mhello", 3); ("hello\027[31m", 3); ("\027]8;;u\007hello\027]8;;\007", 3);
      ("a\027[31mbcdef", 3) ];
  List.iteri
    (fun i s -> pi (Printf.sprintf "twx%d" i) (Tui_util.string_width s))
    [ "\027[1;31mhi\027[0m"; "\027Pz\027\\hi"; "a\027"; "\240\159\135\186\240\159\135\184\240\159\135\168" ];
  let fp label ?home ?forward_slashes ~base input =
    p label (Tui_util.format_path ?home ?forward_slashes ~base input)
  in
  fp "fpx1" ~base:"/a/b" (Some "c/../../d");
  fp "fpx2" ~base:"relative/base" (Some "x");
  fp "fpx3" ~home:"/home/u/" ~base:"/x" (Some "/home/u/docs");
  fp "fpx4" ~base:"C:\\a\\b" (Some "..\\c");
  p "ahx1" (Tui_util.abbreviate_home ~home:"/home/u" "/home/u");
  p "ahx2" (Tui_util.abbreviate_home ~home:"/home/u" "/home/u2");
  List.iteri
    (fun i (w, s) ->
      p (Printf.sprintf "wrx%d" i)
        (String.concat ","
           (List.map (fun (a, b) -> Printf.sprintf "%d-%d" a b)
              (Tui_util.wrap_rows w s))))
    [ (5, "a  b  c"); (2, "abcdef"); (5, "word"); (5, "  lead"); (5, "trail  ") ]
