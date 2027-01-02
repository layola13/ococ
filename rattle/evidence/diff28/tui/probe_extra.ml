open Tui_util
let () =
  let sp l patch size =
    match (try Ok (split_added_patch patch size) with e -> Error (Printexc.to_string e)) with
    | Error e -> Printf.printf "%s EXC:%s\n" l e
    | Ok None -> Printf.printf "%s <none>\n" l
    | Ok (Some cs) -> Printf.printf "%s chunks=%d %s\n" l (List.length cs)
        (String.concat "|" (List.map (fun c -> Printf.sprintf "rows=%d patch=<%s>" c.rows c.patch) cs))
  in
  sp "spx1" "@@ -0,0 +1,10 @@\n+a\n+b\n+c\n+d\n+e\n+f\n+g\n+h\n+i\n+j\n" (-3);
  sp "spx2" "@@ -0,0 +1,1 @@\n+a\n" (-1);
  sp "spx3" "@@ -0,0 +1,2 @@\n+a\n+b\n" (-10);
  sp "spx4" "@@ -0,0 +1,0 @@\n" 0;
  sp "spx5" "no header" 0;
  List.iteri (fun i f -> Printf.printf "fmt%02d <%s>\n" i (Printf.sprintf "%.1f" f))
    [0.25; 0.75; 1.25; -0.25; -0.04; 0.05; 1234.55; 1e20; infinity; neg_infinity; nan; -0.0; 2.675; 999999999999999999.0];
  Printf.printf "bufneg %s\n" (try ignore (Buffer.create (-2)); "ok" with e -> Printexc.to_string e)
