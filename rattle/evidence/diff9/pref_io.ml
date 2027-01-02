  (try Unix.mkdir "pref_root" 0o755 with Unix.Unix_error _ -> ());
  let path = "pref_root/model.json" in
  let read_all p =
    try let ch = open_in_bin p in
      let s = really_input_string ch (in_channel_length ch) in
      close_in ch; hex s
    with _ -> "-" in
  let model p m = { Model_preference.provider_id = p; model_id = m } in
  show_pref 200 (Model_preference.load ~path ());
  Model_preference.save ~path (Model_preference.decode
    (match Json.parse "{\"recent\":[{\"providerID\":\"p\",\"modelID\":\"m\"}],\"favorite\":[],\"variant\":{\"p/m\":\"high\"}}"
     with Ok v -> v | Error _ -> Json.Null));
  Printf.printf "file1 %s\n" (read_all path);
  show_pref 201 (Model_preference.load ~path ());
  Model_preference.save_variant ~path (model "p" "m") (Some "low");
  Printf.printf "file2 %s resolve=%s\n" (read_all path)
    (show_opt (Model_preference.resolve_variant (Model_preference.load ~path ()) (model "p" "m")));
  Model_preference.save_variant ~path (model "p" "m") None;
  Printf.printf "file3 %s resolve=%s\n" (read_all path)
    (show_opt (Model_preference.resolve_variant (Model_preference.load ~path ()) (model "p" "m")));
  Model_preference.save_variant ~path (model "a" "b") (Some "");
  Printf.printf "file4 %s\n" (read_all path);
  Model_preference.add_recent ~path (model "p" "new");
  Model_preference.add_recent ~path (model "p" "new");
  Printf.printf "file5 %s\n" (read_all path);
  Model_preference.set_favorite ~path (model "p" "m") true;
  let t1 = Model_preference.toggle_favorite ~path (model "p" "m") in
  Printf.printf "toggle1 %b file6 %s\n" t1 (read_all path);
  Printf.printf "toggle2 %b\n" (Model_preference.toggle_favorite ~path (model "p" "m"));
  let ch = open_out_bin path in output_string ch "not json"; close_out ch;
  show_pref 202 (Model_preference.load ~path ());
  show_pref 203 (Model_preference.load ~path:"pref_root" ());
  show_pref 204 (Model_preference.load ~path:"pref_root/missing.json" ());
  Model_preference.save ~path:"pref_root/no/dir/model.json" Model_preference.empty;
  Printf.printf "save-nested exists=%b\n" (Sys.file_exists "pref_root/no/dir/model.json");
  Model_preference.save ~path:"pref_root/sub/model.json" Model_preference.empty;
  Printf.printf "save-sub exists=%b file=%s\n" (Sys.file_exists "pref_root/sub/model.json")
    (read_all "pref_root/sub/model.json");
