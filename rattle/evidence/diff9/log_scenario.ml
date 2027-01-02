  Logging.set_sink (Some (fun l -> Printf.printf "sink[%s]\n%!" (hex l)));
  Logging.log Logging.Info "a\n\nb\n";
  Logging.warn "";
  Logging.error "x\ry";
  Logging.debug "\n\n";
  Printf.printf "recent1 %s\n" (String.concat "|" (List.map hex (Logging.recent ())));
  for i = 1 to 205 do Logging.debug (Printf.sprintf "m%d" i) done;
  let r = Logging.recent () in
  Printf.printf "ring len=%d first=%s last=%s\n" (List.length r) (hex (List.hd r)) (hex (List.nth r 199));
  Logging.set_sink None;
  Printf.printf "before-stderr\n%!";
  Logging.info "to-stderr\nsecond";
  Printf.printf "after-stderr recent-last=%s\n" (hex (List.nth (Logging.recent ()) 199));
  Logging.set_sink (Some (fun l -> Printf.printf "sink2[%s]\n%!" (hex l)));
  Logging.info "again";
  Printf.printf "recent-final len=%d last=%s\n" (List.length (Logging.recent ()))
    (hex (List.nth (Logging.recent ()) 199));
