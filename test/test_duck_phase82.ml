(* Phase 82: concurrent-writer corruption (bear's index
   checksum failures on 248-282 MB files).  Root cause
   reproduced at 270 MB before the fix: [save_snapshot]
   wrote every writer's snapshot to the same fixed
   [<path>.tmp]; two concurrent compactions interleaved
   segment/index writes in that temp, the first renamed
   the mixed temp over the live file, and the second kept
   writing its offsets into the live file before its
   rename failed ENOENT -- 3/10 trials left a file whose
   index row checksum mismatched.  Fix: unique O_EXCL
   snapshot temps per writer (pid + counter + time),
   journal appends re-verify inode/size on the opened fd
   and take a non-blocking lock on the data file
   (refusing with the journal retained instead of writing
   into a replaced snapshot or interleaving frames), a
   first lazy-segment open after a concurrent rename
   refuses explicitly instead of reading the replacement
   at stale offsets, rename fsyncs the directory, and
   index checksum errors carry table/column or block
   offset plus expected/actual checksums.  Concurrent
   direct Duck_db writers can still lose each other's
   updates (last rename wins; Duck_backend's lock remains
   the supported multi-process path) -- they just cannot
   leave a torn or mixed file.  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok x -> x | Error e -> failwith e

let contains s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub s i m = needle || go (i + 1))
  in
  m = 0 || go 0

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let body seed len =
  let b = Bytes.create len in
  for i = 0 to len - 1 do
    Bytes.set b i
      (Char.chr (33 + ((seed * 131 + i * 7 + (i lsr 5)) mod 90)))
  done;
  Bytes.unsafe_to_string b

let wait_child pid =
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED 0 -> true
  | _ -> false

let fork_child f =
  flush stdout;
  match Unix.fork () with
  | 0 ->
      let code = try f (); 0 with _ -> 1 in
      Unix._exit code
  | pid -> pid

let wait_for_file path =
  let rec go n =
    if Sys.file_exists path then true
    else if n <= 0 then false
    else begin
      Unix.sleepf 0.005;
      go (n - 1)
    end
  in
  go 2000

let copy_file src dst =
  let ic = open_in_bin src in
  let data =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let oc = open_out_bin dst in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let tmp_leftovers dir base =
  Sys.readdir dir |> Array.to_list
  |> List.filter (fun name ->
         String.length name > String.length base + 5
         && String.sub name 0 (String.length base + 5) = base ^ ".tmp.")

let () =
  let dir = temp_dir "duck82" in
  (* base file: defs/edges/sections, ~14 MB *)
  let base = Filename.concat dir "base.duck" in
  let db = D.open_db () in
  die (D.create_table db "defs" [ "id"; "name"; "body" ]);
  die (D.create_table db "edges" [ "src"; "dst"; "note" ]);
  die (D.create_table db "sections" [ "id"; "def_id"; "text" ]);
  die (D.create_index db "defs" "id");
  die (D.create_index db "edges" "src");
  die (D.create_index db "sections" "def_id");
  for i = 1 to 4000 do
    die
      (D.insert db "defs"
         [ D.Text (Printf.sprintf "def-%06d" i);
           D.Text (Printf.sprintf "name%d" i);
           D.Text (body i 2000) ])
  done;
  for i = 1 to 4000 do
    die
      (D.insert db "edges"
         [ D.Text (Printf.sprintf "def-%06d" (1 + i mod 4000));
           D.Text "def-000002"; D.Text (body (i + 999) 1000) ])
  done;
  for i = 1 to 1000 do
    die
      (D.insert db "sections"
         [ D.Text (Printf.sprintf "sec-%06d" i);
           D.Text (Printf.sprintf "def-%06d" (1 + i mod 4000));
           D.Text (body (i + 5555) 3000) ])
  done;
  die (D.save db base);
  check "base file built" ((Unix.stat base).Unix.st_size > 10_000_000);
  check "no temp leftovers after save"
    (tmp_leftovers dir "base.duck" = []);

  (* ---- 1) concurrent compaction, distinct content ---- *)
  for round = 1 to 3 do
    let path =
      Filename.concat dir (Printf.sprintf "conc%d.duck" round)
    in
    copy_file base path;
    let child seed =
      fork_child (fun () ->
          let cdb = die (D.load path) in
          List.iter
            (fun t -> ignore (die (D.select_all cdb t)))
            [ "defs"; "edges"; "sections" ];
          for k = 1 to 500 do
            die
              (D.insert cdb "edges"
                 [ D.Text "def-000001"; D.Text "def-000002";
                   D.Text (body (seed * 1000000 + k) 1500) ])
          done;
          let ready =
            path ^ ".ready" ^ string_of_int seed
          in
          let oc = open_out ready in
          close_out oc;
          if not (wait_for_file (path ^ ".go")) then exit 2;
          die (D.compact cdb path))
    in
    let p1 = child 11 in
    let p2 = child 22 in
    let ready =
      wait_for_file (path ^ ".ready11")
      && wait_for_file (path ^ ".ready22")
    in
    let oc = open_out (path ^ ".go") in
    close_out oc;
    let ok1 = wait_child p1 in
    let ok2 = wait_child p2 in
    check
      (Printf.sprintf "round %d both concurrent compactions ok"
         round)
      (ready && ok1 && ok2);
    (match D.load path with
     | Error e ->
         check
           (Printf.sprintf "round %d file loads after race: %s"
              round e)
           false
     | Ok vdb ->
         let edges = List.length (die (D.select_all vdb "edges")) in
         let defs = List.length (die (D.select_all vdb "defs")) in
         check
           (Printf.sprintf
              "round %d file whole (one writer's rows, defs \
               intact)"
              round)
           (edges = 4500 && defs = 4000);
         let probe =
           die (D.lookup_by vdb "defs" "id" (D.Text "def-003999"))
         in
         check
           (Printf.sprintf "round %d index probe after race" round)
           (List.length probe = 1));
    check
      (Printf.sprintf "round %d no temp leftovers" round)
      (tmp_leftovers dir (Printf.sprintf "conc%d.duck" round) = [])
  done;

  (* ---- 2) legacy fixed .tmp directory does not block ---- *)
  let path = Filename.concat dir "legacy.duck" in
  copy_file base path;
  Unix.mkdir (path ^ ".tmp") 0o700;
  let ldb = die (D.load path) in
  check "compact succeeds beside legacy .tmp directory"
    (D.compact ldb path = Ok ());
  check "legacy .tmp directory untouched"
    (Sys.is_directory (path ^ ".tmp"));

  (* ---- 3) replaced base: lazy reader refuses explicitly ---- *)
  let path = Filename.concat dir "replaced.duck" in
  copy_file base path;
  let stale = die (D.load path) in
  let other = die (D.load path) in
  die
    (D.insert other "edges"
       [ D.Text "def-000001"; D.Text "def-000002";
         D.Text (body 424242 1500) ]);
  die (D.compact other path);
  die
    (D.insert stale "edges"
       [ D.Text "def-000001"; D.Text "def-000002";
         D.Text (body 777 1500) ]);
  (match D.save stale path with
   | Error msg ->
       check "stale writer save refuses explicitly"
         (contains msg "replaced under us"
         || contains msg "changed under us")
   | Ok () -> check "stale writer save refuses explicitly" false);
  (match D.load path with
   | Ok vdb ->
       check "replacement file still whole"
         (List.length (die (D.select_all vdb "edges")) = 4001)
   | Error _ -> check "replacement file still whole" false);

  (* ---- 4) concurrent append lock: refuse, journal kept ---- *)
  let path = Filename.concat dir "applock.duck" in
  copy_file base path;
  let adb = die (D.load path) in
  die
    (D.insert adb "edges"
       [ D.Text "def-000001"; D.Text "def-000002";
         D.Text (body 31337 1500) ]);
  let holder =
    fork_child (fun () ->
        let fd = Unix.openfile path [ Unix.O_RDWR ] 0o600 in
        Unix.lockf fd Unix.F_LOCK 0;
        let oc = open_out (path ^ ".locked") in
        close_out oc;
        Unix.sleepf 1.0;
        Unix.close fd)
  in
  ignore (wait_for_file (path ^ ".locked"));
  (match D.save adb path with
   | Error msg ->
       check "append under concurrent writer refuses"
         (contains msg "concurrent writer")
   | Ok () -> check "append under concurrent writer refuses" false);
  check "lock holder exits" (wait_child holder);
  check "journal retained: retry after release succeeds"
    (D.save adb path = Ok ());
  (match D.load path with
   | Ok vdb ->
       check "retried append landed exactly once"
         (List.length (die (D.select_all vdb "edges")) = 4001)
   | Error _ -> check "retried append landed exactly once" false);

  (* ---- 5) kill -9 during compaction keeps file whole ---- *)
  let path = Filename.concat dir "kill.duck" in
  copy_file base path;
  let kills_ok = ref true in
  for _ = 1 to 5 do
    let pid =
      fork_child (fun () ->
          let kdb = die (D.load path) in
          for _ = 1 to 100 do
            die (D.compact kdb path)
          done)
    in
    Unix.sleepf 0.05;
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
    ignore (Unix.waitpid [] pid);
    (match D.load path with
     | Ok vdb ->
         if List.length (die (D.select_all vdb "defs")) <> 4000
         then kills_ok := false
     | Error _ -> kills_ok := false)
  done;
  check "kill -9 during compaction: file whole every round"
    !kills_ok;

  (* ---- 6) index checksum error carries location ---- *)
  let path = Filename.concat dir "flip.duck" in
  let fdb = D.open_db () in
  die (D.create_table fdb "defs" [ "id"; "body" ]);
  die (D.create_index fdb "defs" "id");
  let marker = String.make 2000 'M' in
  die (D.insert fdb "defs" [ D.Text "def-000001"; D.Text marker ]);
  die (D.insert fdb "defs" [ D.Text "def-000002"; D.Text (body 5 2000) ]);
  die (D.save fdb path);
  let ic = open_in_bin path in
  let data =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let bytes = Bytes.of_string data in
  let rec find i =
    if String.sub data i 64 = String.make 64 'M' then i
    else find (i + 1)
  in
  let at = find 0 in
  Bytes.set bytes (at + 100) 'X';
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_bytes oc bytes);
  let vdb = die (D.load path) in
  (match D.lookup_by vdb "defs" "id" (D.Text "def-000001") with
   | Error msg ->
       check "index row checksum error names table and checksums"
         (contains msg "index row checksum mismatch on table defs"
         && contains msg "expected" && contains msg "actual")
   | Ok _ ->
       check "index row checksum error names table and checksums"
         false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
