let hex s = let b=Buffer.create 16 in String.iter (fun c->Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s; Buffer.contents b
let () =
  List.iter (fun (a,b)->Printf.printf "concat %S %S = %S\n" a b (Filename.concat a b))
    [("a","b");("a/","b");("a","/b");("","b");("a","");(".","b");("/","b");("a//","b");("a","./b");("a","../b")];
  Printf.printf "dirname %S %S %S\n" (Filename.dirname "a/b") (Filename.dirname "b") (Filename.dirname "/b");
  let a = App.make () in Printf.printf "app %s %s %s ua=%s\n" a.name a.version a.channel (App.useragent a);
  let a = App.make ~name:"" ~version:"1/2" ~channel:"x y" () in Printf.printf "app2 ua=%s\n" (App.useragent a);
  (* pty_info *)
  let show label j = match Pty_info.decode j with
    | Ok i -> Printf.printf "%s ok %s %s pid=%d exit=%s args=%s\n" label i.Pty.id i.Pty.status i.Pty.pid
        (match i.Pty.exit_code with Some n->string_of_int n|None->"-") (String.concat "," i.Pty.args)
    | Error e -> Printf.printf "%s err %s\n" label e in
  let base pid exit = Json.Object ([("id",Json.String "pty1");("title",Json.String "t");("command",Json.String "c");
    ("args",Json.Array [Json.String "a"]);("cwd",Json.String "/");("status",Json.String "running");
    ("pid",Json.Number pid)] @ (match exit with Some e->[("exitCode",Json.Number e)]|None->[])) in
  show "pty-ok" (base "0" None); show "pty-exit" (base "3.0" (Some "2"));
  show "pty-pidneg" (base "-1" None); show "pty-pidfrac" (base "1.5" None);
  show "pty-pidbig" (base "9007199254740992" None); show "pty-exitneg" (base "1" (Some "-2"));
  show "pty-exitnull" (Json.Object [("id",Json.String "pty");("title",Json.String "");("command",Json.String "");
    ("args",Json.Array []);("cwd",Json.String "");("status",Json.String "exited");("pid",Json.Number "1");
    ("exitCode",Json.Null)]);
  show "pty-idshort" (Json.Object [("id",Json.String "pt");("title",Json.String "t");("command",Json.String "c");
    ("args",Json.Array []);("cwd",Json.String "/");("status",Json.String "running");("pid",Json.Number "1")]);
  show "pty-argsbad" (Json.Object [("id",Json.String "ptyx");("title",Json.String "t");("command",Json.String "c");
    ("args",Json.Array [Json.String "a";Json.Number "1"]);("cwd",Json.String "/");("status",Json.String "running");("pid",Json.Number "1")]);
  show "pty-nonobj" (Json.Array []); show "pty-dup" (Json.Object [("id",Json.String "bad");("id",Json.String "pty1");
    ("title",Json.String "t");("command",Json.String "c");("args",Json.Array []);("cwd",Json.String "/");
    ("status",Json.String "running");("pid",Json.Number "1")]);
  (* session_view *)
  let att idle viewed = { Session_view.idle; viewed; outcome=None; updated=99L } in
  let showa l a = Printf.printf "%s idle=%s viewed=%s outcome=%s upd=%Ld unread=%b\n" l
    (match a.Session_view.idle with Some n->Int64.to_string n|None->"-")
    (match a.Session_view.viewed with Some n->Int64.to_string n|None->"-")
    (Option.value a.Session_view.outcome ~default:"-") a.Session_view.updated (Session_view.unread a) in
  showa "sv-empty" (Session_view.empty ~updated:5L);
  showa "sv-view-none" (Session_view.view (att None None) ~idle:10L);
  showa "sv-view-newer" (Session_view.view (att (Some 10L) (Some 3L)) ~idle:11L);
  showa "sv-view-stale" (Session_view.view (att (Some 10L) (Some 8L)) ~idle:5L);
  showa "sv-view-eq" (Session_view.view (att (Some 10L) (Some 10L)) ~idle:10L);
  showa "sv-succ" (Session_view.execution_succeeded (att (Some 10L) (Some 10L)) ~now:9L);
  showa "sv-int-shutdown" (Session_view.execution_interrupted (att (Some 10L) None) ~now:20L ~reason:"shutdown");
  showa "sv-int-user" (Session_view.execution_interrupted (att (Some 10L) None) ~now:20L ~reason:"user");
  let sess idle viewed outcome = { Session.outcome; time_updated=7L; time_idle=idle; time_viewed=viewed } in
  let shows l s = Printf.printf "%s idle=%s viewed=%s outcome=%s\n" l
    (match s.Session.time_idle with Some n->Int64.to_string n|None->"-")
    (match s.Session.time_viewed with Some n->Int64.to_string n|None->"-")
    (Option.value s.Session.outcome ~default:"-") in
  let s=sess (Some 10L) None None in Session_view.apply_execution s ~now:10L ~outcome:"succeeded" ~reason:""; shows "sv-apply-eq" s;
  let s=sess (Some 10L) None (Some "failed") in Session_view.apply_execution s ~now:5L ~outcome:"interrupted" ~reason:"shutdown"; shows "sv-apply-shutdown" s;
  let s=sess (Some Int64.max_int) None None in Session_view.apply_execution s ~now:5L ~outcome:"failed" ~reason:""; shows "sv-apply-max" s;
  let s=sess None None None in Session_view.apply_execution s ~now:5L ~outcome:"weird" ~reason:"x"; shows "sv-apply-weird" s;
  let s=sess (Some 10L) (Some 3L) None in Session_view.apply_view s ~idle:8L; shows "sv-apply-view" s;
  (* tool_wire *)
  Printf.printf "tools %d %s\n" (List.length Tool_wire.overrides)
    (String.concat "," (List.map (fun (n,_,_)->n) Tool_wire.overrides));
  List.iter (fun (n,d,_)-> if n="websearch" then Printf.printf "websearch desc tail %s\n" (String.sub d (String.length d-80) 80)) Tool_wire.overrides;
  (* which: env assoc, sys fallback via real env printed by caller setup *)
  Printf.printf "which slash-nonexec %s\n" (match Which_util.which "/etc/hostname" with Some s->s|None->"-");
  Printf.printf "alias %b\n" (Which_util.is_app_execution_alias "x");
  (* logging *)
  Printf.printf "logfile %s %s %s %s\n" (Logging.file ()) (Logging.file ~local:false ())
    (Logging.file ~channel:"a/b c.d_e-f" ()) (Logging.file ~channel:"" ());
  Printf.printf "trimdue %b %b %b max=%d keep=%d interval=%g cap=%d\n"
    (Logging.trim_due ~last:0. ~now:3599.9) (Logging.trim_due ~last:0. ~now:3600.)
    (Logging.trim_due ~last:100. ~now:50.) Logging.log_max_bytes Logging.log_keep_bytes
    Logging.log_trim_interval_seconds Logging.capacity;
  Logging.set_sink (Some (fun l->Printf.printf "sink[%s]\n" l));
  Logging.log Logging.Info "a\n\nb\n"; Logging.warn "";
  Printf.printf "recent %s\n" (String.concat "|" (Logging.recent ()));
  for i=1 to 205 do Logging.debug (Printf.sprintf "m%d" i) done;
  let r=Logging.recent () in Printf.printf "ring len=%d first=%s last=%s\n" (List.length r) (List.hd r) (List.nth r 199);
  Logging.set_sink None;
  (* kv prefix_end *)
  List.iter (fun p->Printf.printf "prefix_end %s = %s\n" (hex p)
    (match Kv.prefix_end p with Some s->hex s|None->"-"))
    ["";"a";"ab";"\xc0\x80";"\xff\x80\x80\x80";"\xe0\x80\x80";"\xc3\xa9";"\xf4\x8f\xbf\xbf";"a\xf4\x8f\xbf\xbf";"\xed\x9f\xbf";"\xee\x80\x80";"\xc2\x80";"z\xc2\x9f"];
  (* model_preference *)
  let pref = Model_preference.decode (Json.Object [("recent",Json.Array [
      Json.Object [("providerID",Json.String "p");("modelID",Json.String "m")];
      Json.Object [("providerID",Json.String "");("modelID",Json.String "m")];
      Json.String "x"]);
    ("variant",Json.Object [("p/m",Json.String "default");("",Json.String "v");("a/b",Json.String "");("c/d",Json.Number "1")])]) in
  Printf.printf "pref recent=%d variant=%s resolve=%s encode=%s\n" (List.length pref.recent)
    (String.concat "," (List.map (fun (k,v)->k^"="^v) pref.variant))
    (match Model_preference.resolve_variant pref {provider_id="p";model_id="m"} with Some s->s|None->"-")
    (Json.to_string (Model_preference.encode pref));
  Printf.printf "filepath %s\n" (Model_preference.file_path ());
  let many = List.init 12 (fun i->{Model_preference.provider_id="p";model_id=string_of_int i}) in
  Printf.printf "recent_models %s\n" (String.concat ","
    (List.map (fun m->m.Model_preference.model_id)
      (Model_preference.recent_models {provider_id="p";model_id="3"} many)));
  Printf.printf "fav %s\n" (String.concat ","
    (List.map Model_preference.key (Model_preference.favorite_models
      {provider_id="p";model_id="m"} [{provider_id="p";model_id="m"};{provider_id="a";model_id="b"}] true)))
