(* File IO sample: write / append / read back / stat / remove in
   the process cwd. The harness runs every side (stock OCaml for
   the expected output, SA interp, build-js + node) in its own
   fresh temp cwd, so the relative path below is deterministic
   and no mtime/inode data is printed. *)

let path = "js_sa_file_io.txt"

let () =
  let oc = open_out path in
  output_string oc "alpha\nbeta\n";
  close_out oc;
  let oc = open_out_gen [ Open_append; Open_text ] 0o644 path in
  output_string oc "gamma\n";
  close_out oc;
  let st = Unix.stat path in
  Printf.printf "size=%d kind=%s\n" st.Unix.st_size
    (match st.Unix.st_kind with
     | Unix.S_REG -> "reg"
     | Unix.S_DIR -> "dir"
     | _ -> "other");
  let ic = open_in path in
  let rec loop n =
    match input_line ic with
    | line ->
        Printf.printf "line%d=%s\n" n line;
        loop (n + 1)
    | exception End_of_file -> n
  in
  let lines = loop 0 in
  close_in ic;
  Printf.printf "lines=%d exists=%b\n" lines (Sys.file_exists path);
  Sys.remove path;
  Printf.printf "after remove exists=%b\n" (Sys.file_exists path)
