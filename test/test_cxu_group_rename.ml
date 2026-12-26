(* cxu group rename: first-level Rename group row in the
   group panel (was buried in Edit group fields), reusing
   cxu-group-set name=; rename moves the group id so the
   synced provider entry cxu-<provider>-<group> follows,
   the old entry is removed, the active model remaps, and
   duplicate names are rejected. *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in (command ^ " 2>&1") in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  let status = Unix.close_process_in channel in
  (Buffer.contents buffer, status = Unix.WEXITED 0)

let read_file path =
  let ic = open_in_bin path in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buffer

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth <= 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  (* panel: Rename group is a first-level row *)
  let panels =
    read_file (Filename.concat plugin "cxu_panels.ml")
  in
  check "first-level Rename group row"
    (contains panels "\"Rename group\"");
  check "Edit group fields notes name"
    (contains panels "incl. name");
  let _, ok =
    run_capture ("cd " ^ Filename.quote plugin ^ " && ./build.sh")
  in
  check "cxu built" ok;
  let cxu = Filename.concat plugin "cxu" in
  let home = Filename.temp_file "cxu-rename-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  let config = Filename.concat home ".config/opencode" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote config));
  let run args =
    run_capture
      ("HOME=" ^ Filename.quote home ^ " XDG_CONFIG_HOME="
      ^ Filename.quote (Filename.concat home ".config") ^ " "
      ^ Filename.quote cxu ^ " " ^ args)
  in
  let _, ok = run "gateway off" in
  check "gateway off" ok;
  let out, ok =
    run
      "add anyrouter http://127.0.0.1:9/v1 sk-test123 openai \
       models=m1"
  in
  check ("add: " ^ out) ok;
  let _, ok = run "use anyrouter default m1" in
  check "use" ok;
  let _, ok =
    run "group-add anyrouter vip keys=sk-test456 models=m2"
  in
  check "group-add vip" ok;
  let _, ok =
    run
      "group-set anyrouter vip enableFallback=true \
       fallbackGroupName=default"
  in
  check "fallback set" ok;
  (* duplicate name rejected, nothing changes *)
  let out, ok = run "group-set anyrouter default name=vip" in
  check "collision rejected" (not ok);
  check "collision message"
    (contains out "group already exists: vip");
  (* rename: id + synced entry follow, old entry removed,
     active model remapped, fallback reference updated *)
  let out, ok = run "group-set anyrouter default name=main" in
  check ("rename: " ^ out) ok;
  check "rename message" (contains out "renamed to main");
  let synced =
    read_file (Filename.concat config "opencode.json")
  in
  check "new entry synced"
    (contains synced "cxu-9-anyrouter-main");
  check "old entry removed"
    (not (contains synced "cxu-9-anyrouter-default"));
  check "active model remapped"
    (contains synced "\"cxu-9-anyrouter-main/m1\"");
  let store = read_file (Filename.concat config "cxu.json") in
  check "fallback ref updated"
    (contains store "\"fallbackGroupName\": \"main\"");
  let out, ok = run "list" in
  check "list ok" ok;
  check "list shows main" (contains out "main [enabled]");
  check "list drops default"
    (not (contains out "default [enabled]"));
  (* reserved / empty names rejected *)
  let _, ok = run "group-set anyrouter main name=auto" in
  check "auto reserved" (not ok);
  print_endline "test_cxu_group_rename ok"
