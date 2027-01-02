let () =
  List.iter
    (fun name ->
      match Completions.script name with
      | Some s ->
          let oc = open_out_bin ("script_" ^ name ^ ".bin") in
          output_string oc s; close_out oc
      | None -> failwith name)
    [ "bash"; "zsh"; "fish"; "powershell" ];
  let oc = open_out_bin "shell_b64.bin" in
  output_string oc Web_shell_snapshot.gzip_base64; close_out oc
