(* par699: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/core/src/plugin/provider/{amazon-bedrock,
   google-vertex}.ts, dialogs/integration/{mod,form}.rs;
   recent test_par687/691/695.ml checked first, so the
   gateway/Azure/Cloudflare form work is not repeated).

   Gap fixed: the Bedrock aws-profile and Vertex google-adc
   external connect forms offer what the local AWS / gcloud
   configuration already names -- discovered profile / project /
   location options, a "Found N ..." count description, and
   project/location defaults leading the lists. The replica
   hardcoded "No profiles/projects found" with no options and a
   fixed global location, even on machines whose ~/.aws and
   ~/.config/gcloud name profiles and projects. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par699: " ^ name)

let getenv_of env name = List.assoc_opt name env

let profiles ?config ?credentials () =
  Connect.aws_profiles ~config ~credentials

let discovery ?config_project ?config_location ?(env = [])
    ?(contents = []) ?adc () =
  Connect.vertex_discovery ~config_project ~config_location
    ~getenv:(getenv_of env) ~config_contents:contents
    ~adc_quota_project:adc

let str value = Json.String value

let () =
  (* --- amazon-bedrock.ts profiles: config prefixes all but
     "default" with "profile ", credentials are bare --- *)
  check "no aws files, no profiles" (profiles () = []);
  check "config default and profile sections"
    (profiles
       ~config:
         "[default]\nregion = us-east-1\n[profile dev]\n[other]\n\
          [profile  spaced ]\n"
       ()
     = [ "default"; "dev"; "spaced" ]);
  check "bare config section is not a profile"
    (profiles ~config:"[dev]\n[sso-session mine]\n" () = []);
  check "credentials bare names, profile prefix stays literal"
    (profiles ~credentials:"[dev]\n[profile literal]\n" ()
     = [ "dev"; "profile literal" ]);
  check "dedup across both files, sorted"
    (profiles ~config:"[profile zeta]\n[default]\n"
       ~credentials:"[alpha]\n[default]\n[zeta]\n" ()
     = [ "alpha"; "default"; "zeta" ]);
  check "indented and trailing-text sections match"
    (profiles ~credentials:"  [dev] # comment\n\t[ops]\n" ()
     = [ "dev"; "ops" ]);
  check "second section on a line does not match ^"
    (profiles ~credentials:"[dev] [ops]\n" () = [ "dev" ]);
  check "empty and blank sections drop"
    (profiles ~config:"[]\n[ ]\n[profile]\n[profile ]\n"
       ~credentials:"[ ]\n" ()
     = []);
  check "crlf sections"
    (profiles ~credentials:"[dev]\r\n[ops]\r\n" () = [ "dev"; "ops" ]);
  check "section name trimmed inside brackets"
    (profiles ~config:"[ profile dev ]\n" () = [ "dev" ]);
  (* toSorted() is UTF-16 code-unit order: a supplementary
     character (high surrogate D800) precedes U+E000, where
     UTF-8 byte order would reverse them *)
  check "profiles sort by utf16 units"
    (profiles ~credentials:"[\u{e000}x]\n[\u{10000}]\n" ()
     = [ "\u{10000}"; "\u{e000}x" ]);
  (* --- the aws-profile form carries the discovered options --- *)
  let field =
    match Connect.bedrock_profile_form [] with
    | [ field ] -> field
    | _ -> failwith "par699: bedrock form shape"
  in
  check "bedrock empty form"
    (field.key = "profile" && field.field_type = "string"
    && field.title = Some "AWS profile"
    && field.description
       = Some "No profiles found in your AWS configuration."
    && field.required && field.custom && field.min_length = Some 1
    && field.pattern = Some "\\S"
    && field.placeholder = Some "Profile name" && field.options = []
    && field.has_options && field.default = None);
  let field =
    match Connect.bedrock_profile_form [ "dev" ] with
    | [ field ] -> field
    | _ -> failwith "par699: bedrock form shape"
  in
  check "bedrock one profile singular, option carried"
    (field.description
     = Some "Found 1 profile in your AWS configuration."
    && field.options = [ ("dev", "dev") ] && field.default = None);
  let field =
    match Connect.bedrock_profile_form [ "dev"; "ops" ] with
    | [ field ] -> field
    | _ -> failwith "par699: bedrock form shape"
  in
  check "bedrock many profiles plural"
    (field.description
     = Some "Found 2 profiles in your AWS configuration."
    && field.options = [ ("dev", "dev"); ("ops", "ops") ]);
  (* --- google-vertex.ts gcloud scan: /^key\s*=\s*(\S+)/gm --- *)
  check "ini values in order"
    (Connect.gcloud_ini_values "region"
       "region = us-central1\nregion=europe-west1\n"
     = [ "us-central1"; "europe-west1" ]);
  check "ini key must start the line"
    (Connect.gcloud_ini_values "project" " project = indented\n" = []);
  check "ini longer key does not match"
    (Connect.gcloud_ini_values "project" "projectx = nope\n" = []);
  check "ini value is one token"
    (Connect.gcloud_ini_values "project" "project = mine # comment\n"
     = [ "mine" ]);
  check "ini whitespace runs may cross lines"
    (Connect.gcloud_ini_values "project" "project\n=\n  crossed\n"
     = [ "crossed" ]);
  check "ini missing value does not match"
    (Connect.gcloud_ini_values "project" "project = \n" = []);
  (* --- vertex discovery: resolved, configured, adc --- *)
  check "bare discovery"
    (discovery () = ([], [ "global"; "us"; "eu" ]));
  check "configured project and location lead"
    (discovery ~config_project:(str "mine")
       ~config_location:(str "us-central1") ()
     = ([ "mine" ], [ "us-central1"; "global"; "us"; "eu" ]));
  check "configured location global dedups"
    (discovery ~config_location:(str "global") ()
     = ([], [ "global"; "us"; "eu" ]));
  check "env project chain order"
    (discovery
       ~env:
         [ ("GCLOUD_PROJECT", "fourth"); ("GCP_PROJECT", "third");
           ("GOOGLE_CLOUD_PROJECT", "second") ]
       ()
     = ([ "second" ], [ "global"; "us"; "eu" ]));
  check "env location chain"
    (discovery ~env:[ ("VERTEX_LOCATION", "asia-east1") ] ()
     = ([], [ "asia-east1"; "global"; "us"; "eu" ]));
  (* ?? semantics: a present non-string configured value blocks
     the environment, then fails the typeof check *)
  check "non-string configured project blocks env"
    (discovery ~config_project:(Json.Number "1")
       ~env:[ ("GOOGLE_VERTEX_PROJECT", "env-project") ] ()
     = ([], [ "global"; "us"; "eu" ]));
  check "null configured project falls through to env"
    (discovery ~config_project:Json.Null
       ~env:[ ("GOOGLE_VERTEX_PROJECT", "env-project") ] ()
     = ([ "env-project" ], [ "global"; "us"; "eu" ]));
  (* an empty env value is set, so it wins the chain; the
     project then filters out, the location stays first *)
  check "empty env project wins and filters"
    (discovery
       ~env:
         [ ("GOOGLE_VERTEX_PROJECT", "");
           ("GOOGLE_CLOUD_PROJECT", "second") ]
       ()
     = ([], [ "global"; "us"; "eu" ]));
  check "empty env location stays first"
    (discovery ~env:[ ("GOOGLE_VERTEX_LOCATION", "") ] ()
     = ([], [ ""; "global"; "us"; "eu" ]));
  check "empty configured project shadows env"
    (discovery ~config_project:(str "")
       ~env:[ ("GOOGLE_VERTEX_PROJECT", "env-project") ] ()
     = ([], [ "global"; "us"; "eu" ]));
  (* gcloud configurations: first project= per file in order,
     every region=, adc quota project last, deduped *)
  check "gcloud projects and regions"
    (discovery
       ~contents:
         [ "project = alpha\nregion = us-central1\nregion = us\n";
           "project = beta\nproject = ignored\nregion = eu-west1\n" ]
       ~adc:"quota" ()
     = ( [ "alpha"; "beta"; "quota" ],
         [ "global"; "us"; "eu"; "us-central1"; "eu-west1" ] ));
  check "resolved project dedups against gcloud and adc"
    (discovery ~config_project:(str "alpha")
       ~contents:[ "project = alpha\n" ] ~adc:"alpha" ()
     = ([ "alpha" ], [ "global"; "us"; "eu" ]));
  check "empty adc quota project filters"
    (discovery ~adc:"" () = ([], [ "global"; "us"; "eu" ]));
  (* --- decodeADCFile --- *)
  check "adc quota project"
    (Connect.adc_quota_project
       (Some "{\"quota_project_id\": \"mine\", \"type\": \"authorized_user\"}")
     = Some "mine");
  check "adc without quota project"
    (Connect.adc_quota_project (Some "{\"type\": \"authorized_user\"}")
     = None);
  check "adc non-string quota project fails decode"
    (Connect.adc_quota_project (Some "{\"quota_project_id\": 1}") = None);
  check "adc invalid json"
    (Connect.adc_quota_project (Some "not json") = None);
  check "adc non-object"
    (Connect.adc_quota_project (Some "[\"quota_project_id\"]") = None);
  check "adc absent" (Connect.adc_quota_project None = None);
  (* --- gcloud directory lookup --- *)
  let dir env ~is_windows =
    Connect.gcloud_dir ~getenv:(getenv_of env) ~home:"/home/me"
      ~is_windows
  in
  check "gcloud dir default"
    (dir [] ~is_windows:false = "/home/me/.config/gcloud");
  check "gcloud dir cloudsdk absolute"
    (dir [ ("CLOUDSDK_CONFIG", "/opt/gcloud") ] ~is_windows:false
     = "/opt/gcloud");
  check "gcloud dir cloudsdk tilde"
    (dir [ ("CLOUDSDK_CONFIG", "~") ] ~is_windows:false = "/home/me");
  check "gcloud dir cloudsdk tilde path"
    (dir [ ("CLOUDSDK_CONFIG", "~/gcloud") ] ~is_windows:false
     = "/home/me/gcloud");
  check "gcloud dir empty cloudsdk falls through"
    (dir [ ("CLOUDSDK_CONFIG", "") ] ~is_windows:false
     = "/home/me/.config/gcloud");
  check "gcloud dir windows appdata"
    (dir [ ("APPDATA", "C:/Users/me/AppData/Roaming") ] ~is_windows:true
     = "C:/Users/me/AppData/Roaming/gcloud");
  check "gcloud dir posix ignores appdata"
    (dir [ ("APPDATA", "/appdata") ] ~is_windows:false
     = "/home/me/.config/gcloud");
  check "gcloud dir empty appdata falls through"
    (dir [ ("APPDATA", "") ] ~is_windows:true
     = "/home/me/.config/gcloud");
  (* --- configuration order: active first, then locale --- *)
  check "config names active first"
    (Connect.gcloud_config_names ~active_config:(Some "work\n")
       ~names:[ "config_default"; "config_work"; "other"; "config_alpha" ]
     = [ "config_work"; "config_alpha"; "config_default" ]);
  check "config names default active"
    (Connect.gcloud_config_names ~active_config:None
       ~names:[ "config_work"; "config_default" ]
     = [ "config_default"; "config_work" ]);
  check "config names blank active means default"
    (Connect.gcloud_config_names ~active_config:(Some "  \n")
       ~names:[ "config_work"; "config_default" ]
     = [ "config_default"; "config_work" ]);
  check "config names locale order"
    (Connect.gcloud_config_names ~active_config:(Some "missing")
       ~names:[ "config_B"; "config_a" ]
     = [ "config_a"; "config_B" ]);
  (* --- the google-adc form carries options and defaults --- *)
  let project, location =
    match
      Connect.vertex_adc_form ~projects:[]
        ~locations:[ "global"; "us"; "eu" ]
    with
    | [ project; location ] -> (project, location)
    | _ -> failwith "par699: vertex form shape"
  in
  check "vertex empty project field"
    (project.key = "project" && project.title = Some "Google Cloud project"
    && project.description
       = Some "No projects found in your gcloud configuration."
    && project.required && project.custom && project.min_length = Some 1
    && project.pattern = Some "\\S"
    && project.placeholder = Some "Project ID" && project.options = []
    && project.has_options && project.default = None);
  check "vertex location field"
    (location.key = "location" && location.title = Some "Location"
    && location.description
       = Some
           "global serves the most models. Use us, eu, or a single \
            region for data residency or regional quota."
    && location.required && location.custom
    && location.placeholder = Some "Location"
    && location.options
       = [ ("global", "global"); ("us", "us"); ("eu", "eu") ]
    && location.default = Some (Json.String "global"));
  let project, location =
    match
      Connect.vertex_adc_form ~projects:[ "mine"; "other" ]
        ~locations:[ "us-central1"; "global"; "us"; "eu" ]
    with
    | [ project; location ] -> (project, location)
    | _ -> failwith "par699: vertex form shape"
  in
  check "vertex discovered defaults lead"
    (project.description
     = Some "Found 2 projects in your gcloud configuration."
    && project.options = [ ("mine", "mine"); ("other", "other") ]
    && project.default = Some (Json.String "mine")
    && location.default = Some (Json.String "us-central1"));
  let project, _ =
    match
      Connect.vertex_adc_form ~projects:[ "only" ]
        ~locations:[ "global"; "us"; "eu" ]
    with
    | [ project; location ] -> (project, location)
    | _ -> failwith "par699: vertex form shape"
  in
  check "vertex one project singular"
    (project.description
     = Some "Found 1 project in your gcloud configuration."
    && project.default = Some (Json.String "only"))
