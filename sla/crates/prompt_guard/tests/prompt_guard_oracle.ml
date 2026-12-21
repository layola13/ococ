(* Differential oracle for the prompt_guard crate. Runs the
   original lib/prompt_guard.ml with the real lib/json.ml
   (both extracted verbatim from git e5af7620 by the runner):
   the 5 PRE rows (ae11_s14pre oracle row set) verbatim, then
   validate branch coverage mirrored in the SLA harness. *)

let line label value = Printf.printf "%s=%s\n" label value

let result_s = function
  | Ok () -> "ok:unit"
  | Error message -> "err:" ^ message

let check label ~system ~tools edited =
  line label (result_s (Prompt_guard.validate ~system ~tools edited))

let jstr s = Json.String s
let jarr items = Json.Array items
let jobj fields = Json.Object fields

let sys_arr parts = jarr (List.map jstr parts)

let tool_obj (name, description) =
  jobj [ ("name", jstr name); ("description", jstr description) ]

let tools_arr tools = jarr (List.map tool_obj tools)

let edited system tools =
  jobj [ ("system", sys_arr system); ("tools", tools_arr tools) ]

let read = ("read", "Read a file")
let edit = ("edit", "Edit a file")

let () =
  (* PRE rows, verbatim cases *)
  let tools = [ ("read", "Read a file"); ("edit", "Edit a file") ] in
  let edited_pre system tools =
    Json.Object
      [
        ("system", Json.Array (List.map (fun s -> Json.String s) system));
        ( "tools",
          Json.Array
            (List.map
               (fun (name, description) ->
                 Json.Object
                   [
                     ("name", Json.String name);
                     ("description", Json.String description);
                   ])
               tools) );
      ]
  in
  line "prompt_guard.same"
    (result_s
       (Prompt_guard.validate ~system:[ "sys a"; "sys b" ] ~tools
          (edited_pre [ "sys a"; "sys b" ] tools)));
  line "prompt_guard.system_changed"
    (result_s
       (Prompt_guard.validate ~system:[ "sys a" ] ~tools
          (edited_pre [ "sys rewritten" ] tools)));
  line "prompt_guard.tool_changed"
    (result_s
       (Prompt_guard.validate ~system:[ "sys a" ] ~tools
          (edited_pre [ "sys a" ] [ ("read", "Read everything") ])));
  line "prompt_guard.missing_fields"
    (result_s
       (Prompt_guard.validate ~system:[] ~tools:[] (Json.Object [])));
  line "prompt_guard.error_message" Prompt_guard.error_message;

  (* empty / shape basics *)
  check "empty_ok" ~system:[] ~tools:[] (edited [] []);
  check "empty_system_tools_ok" ~system:[] ~tools:[ read ]
    (edited [] [ read ]);
  check "system_only_ok" ~system:[ "a" ] ~tools:[] (edited [ "a" ] []);
  check "system_order" ~system:[ "a"; "b" ] ~tools:[ read ]
    (edited [ "b"; "a" ] [ read ]);
  check "tools_order" ~system:[ "a" ] ~tools:[ read; edit ]
    (edited [ "a" ] [ edit; read ]);
  check "system_extra" ~system:[ "a" ] ~tools:[] (edited [ "a"; "b" ] []);
  check "system_missing_elem" ~system:[ "a"; "b" ] ~tools:[]
    (edited [ "a" ] []);
  check "tools_extra" ~system:[] ~tools:[ read ] (edited [] [ read; edit ]);
  check "tools_missing_elem" ~system:[] ~tools:[ read; edit ]
    (edited [] [ read ]);
  check "system_dup_elem" ~system:[ "a"; "a" ] ~tools:[]
    (edited [ "a"; "a" ] []);
  check "tools_dup_elem" ~system:[] ~tools:[ read; read ]
    (edited [] [ read; read ]);

  (* missing / non-array / non-object edited *)
  check "missing_system" ~system:[] ~tools:[]
    (jobj [ ("tools", tools_arr []) ]);
  check "missing_tools" ~system:[] ~tools:[]
    (jobj [ ("system", sys_arr []) ]);
  check "system_nonarray_string" ~system:[ "a" ] ~tools:[]
    (jobj [ ("system", jstr "a"); ("tools", tools_arr []) ]);
  check "system_nonarray_null" ~system:[] ~tools:[]
    (jobj [ ("system", Json.Null); ("tools", tools_arr []) ]);
  check "tools_nonarray_object" ~system:[] ~tools:[]
    (jobj [ ("system", sys_arr []); ("tools", jobj []) ]);
  check "tools_nonarray_number" ~system:[] ~tools:[]
    (jobj [ ("system", sys_arr []); ("tools", Json.Number "3") ]);
  check "edited_array" ~system:[] ~tools:[] (jarr []);
  check "edited_null" ~system:[] ~tools:[] Json.Null;
  check "edited_string" ~system:[] ~tools:[] (jstr "x");
  check "edited_bool" ~system:[] ~tools:[] (Json.Bool true);
  check "edited_number" ~system:[] ~tools:[] (Json.Number "1");
  check "system_key_case" ~system:[] ~tools:[]
    (jobj [ ("System", sys_arr []); ("tools", tools_arr []) ]);
  check "tools_key_case" ~system:[] ~tools:[]
    (jobj [ ("system", sys_arr []); ("Tools", tools_arr []) ]);

  (* non-string system elements are filtered *)
  check "system_filter_mixed" ~system:[ "a"; "b" ] ~tools:[]
    (jobj
       [
         ( "system",
           jarr
             [
               jstr "a";
               Json.Number "1";
               Json.Bool true;
               Json.Null;
               jarr [ jstr "x" ];
               jobj [ ("k", jstr "v") ];
               jstr "b";
             ] );
         ("tools", tools_arr []);
       ]);
  check "system_filter_all" ~system:[] ~tools:[]
    (jobj
       [
         ("system", jarr [ Json.Number "1"; Json.Bool false; Json.Null ]);
         ("tools", tools_arr []);
       ]);
  check "system_filter_number_not_string" ~system:[ "1" ] ~tools:[]
    (jobj
       [
         ("system", jarr [ Json.Number "1" ]);
         ("tools", tools_arr []);
       ]);
  check "system_filter_bool_not_string" ~system:[ "true" ] ~tools:[]
    (jobj
       [
         ("system", jarr [ Json.Bool true ]);
         ("tools", tools_arr []);
       ]);

  (* tool items without string name+description are filtered *)
  check "tool_missing_desc_filtered" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr [ tool_obj read; jobj [ ("name", jstr "edit") ] ] );
       ]);
  check "tool_missing_name_filtered" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [ jobj [ ("description", jstr "Edit a file") ]; tool_obj read ]
         );
       ]);
  check "tool_name_nonstring_filtered" ~system:[] ~tools:[]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jobj
                 [ ("name", Json.Number "1"); ("description", jstr "d") ];
             ] );
       ]);
  check "tool_desc_nonstring_filtered" ~system:[] ~tools:[]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jobj [ ("name", jstr "read"); ("description", Json.Null) ];
             ] );
       ]);
  check "tool_nonobject_filtered" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jstr "read";
               Json.Number "2";
               Json.Null;
               jarr [];
               tool_obj read;
             ] );
       ]);
  check "tool_extra_fields_ok" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jobj
                 [
                   ("name", jstr "read");
                   ("description", jstr "Read a file");
                   ("input_schema", jobj []);
                 ];
             ] );
       ]);
  check "tool_swapped_values" ~system:[] ~tools:[ read ]
    (edited [] [ ("Read a file", "read") ]);
  check "tool_name_case" ~system:[] ~tools:[ read ]
    (edited [] [ ("Read", "Read a file") ]);
  check "tool_desc_empty_vs_full" ~system:[] ~tools:[ ("read", "") ]
    (edited [] [ read ]);

  (* duplicate fields: Json.find takes the first *)
  check "dup_system_first_good" ~system:[ "a" ] ~tools:[]
    (jobj
       [
         ("system", sys_arr [ "a" ]);
         ("system", sys_arr [ "b" ]);
         ("tools", tools_arr []);
       ]);
  check "dup_system_first_bad" ~system:[ "a" ] ~tools:[]
    (jobj
       [
         ("system", sys_arr [ "b" ]);
         ("system", sys_arr [ "a" ]);
         ("tools", tools_arr []);
       ]);
  check "dup_tools_first_good" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ("tools", tools_arr [ read ]);
         ("tools", tools_arr []);
       ]);
  check "dup_tools_first_bad" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ("tools", tools_arr []);
         ("tools", tools_arr [ read ]);
       ]);
  check "dup_name_first_good" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jobj
                 [
                   ("name", jstr "read");
                   ("name", jstr "edit");
                   ("description", jstr "Read a file");
                 ];
             ] );
       ]);
  check "dup_desc_first_bad" ~system:[] ~tools:[ read ]
    (jobj
       [
         ("system", sys_arr []);
         ( "tools",
           jarr
             [
               jobj
                 [
                   ("name", jstr "read");
                   ("description", jstr "changed");
                   ("description", jstr "Read a file");
                 ];
             ] );
       ]);

  (* field order / extra fields / content edges *)
  check "fields_reversed_ok" ~system:[ "a" ] ~tools:[ read ]
    (jobj [ ("tools", tools_arr [ read ]); ("system", sys_arr [ "a" ]) ]);
  check "extra_top_fields_ok" ~system:[ "a" ] ~tools:[]
    (jobj
       [
         ("model", jstr "m");
         ("system", sys_arr [ "a" ]);
         ("tools", tools_arr []);
         ("temperature", Json.Number "0");
       ]);
  check "empty_strings_ok" ~system:[ "" ] ~tools:[ ("", "") ]
    (edited [ "" ] [ ("", "") ]);
  check "empty_vs_missing_elem" ~system:[ "" ] ~tools:[] (edited [] []);
  check "unicode_ok" ~system:[ "caf\195\169 \226\128\148" ]
    ~tools:[ ("t", "d\195\169") ]
    (edited [ "caf\195\169 \226\128\148" ] [ ("t", "d\195\169") ]);
  check "unicode_diff" ~system:[ "caf\195\169" ] ~tools:[]
    (edited [ "cafe" ] []);
  check "newline_tab_ok" ~system:[ "a\nb\tc" ] ~tools:[]
    (edited [ "a\nb\tc" ] []);
  check "long_system_ok"
    ~system:[ "s1"; "s2"; "s3"; "s4"; "s5" ]
    ~tools:[ read; edit ]
    (edited [ "s1"; "s2"; "s3"; "s4"; "s5" ] [ read; edit ]);
  check "long_system_last_diff"
    ~system:[ "s1"; "s2"; "s3"; "s4"; "s5" ]
    ~tools:[]
    (edited [ "s1"; "s2"; "s3"; "s4"; "sX" ] []);
  check "both_wrong" ~system:[ "a" ] ~tools:[ read ]
    (edited [ "b" ] [ edit ])
