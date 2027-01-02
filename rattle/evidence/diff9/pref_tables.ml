  let model p m = { Model_preference.provider_id = p; model_id = m } in
  let many = List.init 12 (fun i -> model "p" (string_of_int i)) in
  Printf.printf "recent-models %s\n" (show_models (Model_preference.recent_models (model "p" "3") many));
  Printf.printf "recent-models2 %s\n" (show_models (Model_preference.recent_models (model "p" "new") []));
  Printf.printf "recent-models3 %s\n" (show_models (Model_preference.recent_models (model "a" "b")
    [model "a" "b"; model "a" "b"; model "c" "d"]));
  Printf.printf "fav1 %s\n" (show_models (Model_preference.favorite_models (model "p" "m")
    [model "p" "m"; model "a" "b"] true));
  Printf.printf "fav2 %s\n" (show_models (Model_preference.favorite_models (model "p" "m")
    [model "p" "m"; model "a" "b"] false));
  Printf.printf "fav3 %s\n" (show_models (Model_preference.favorite_models (model "x" "y") [] true));
  Printf.printf "empty-encode %s\n" (hex (Json.to_string (Model_preference.encode Model_preference.empty)));
