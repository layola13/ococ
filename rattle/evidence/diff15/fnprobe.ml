let () =
  List.iter (fun s -> Printf.printf "%S rel=%b\n" s (Filename.is_relative s))
    [""; "/"; "/a"; "a"; "./a"; "../a"; "//a"]
