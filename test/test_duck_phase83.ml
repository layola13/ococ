(* Phase 83: fork-shared snap_fd offset race (bear's C1).
   [base_fd] caches one read fd per db value and every lazy
   read is [Unix.lseek] + [Unix.read] on it (OCaml 4.14
   [Unix] has no pread).  After [Unix.fork] the child
   inherits that fd, and parent and child share one open
   file description -- one file offset.  Concurrent
   lseek+read pairs in the two processes move each other's
   offset mid-read, so a lookup reads shifted bytes and
   reports a checksum mismatch ("corrupt db file") or
   returns a wrong row, while the file on disk is intact.
   That is a second, independent root cause next to the
   phase-82 shared snapshot temp: bear's two corruption
   sightings may be either one, or both stacked.

   Fix: [snap_fd] records the pid that opened it;
   [base_fd] in a different pid closes the inherited fd
   (closing in the child does not affect the parent) and
   opens its own -- automatic after-fork, no caller
   action needed.  [drop_snap_fd] / [after_fork] are also
   exported for callers (bear) that want to drop/reopen
   explicitly right after fork.  Format stays DUCKDB7.
   Honest bound: one db value shared by threads of one
   process is still not thread-safe; callers serialize,
   as before.  Synthetic data only. *)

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

let nrows = 4000

(* body encodes its id, so a shifted/wrong-row read is
   detectable even when no checksum fires *)
let body_of i =
  let tag = Printf.sprintf "id=%06d;" i in
  let b = Bytes.create 2000 in
  for k = 0 to 1999 do
    Bytes.set b k tag.[k mod String.length tag]
  done;
  Bytes.unsafe_to_string b

let id_of i = Printf.sprintf "def-%06d" i

(* [lookups] pseudo-random indexed lookups, each verified
   byte-for-byte; returns (errors, first_error_message) *)
let hammer db seed lookups =
  let errors = ref 0 in
  let first = ref "" in
  let note msg =
    incr errors;
    if !first = "" then first := msg
  in
  let state = ref (seed * 2654435761 + 97) in
  for _ = 1 to lookups do
    state := (!state * 1103515245 + 12345) land 0x3fffffff;
    let i = 1 + (!state mod nrows) in
    match D.lookup_by db "defs" "id" (D.Text (id_of i)) with
    | Error e -> note (Printf.sprintf "lookup %s: %s" (id_of i) e)
    | Ok [ [ D.Text id; D.Text body ] ] ->
        if id <> id_of i || body <> body_of i then
          note
            (Printf.sprintf "wrong row for %s (got %s)" (id_of i)
               id)
    | Ok rows ->
        note
          (Printf.sprintf "lookup %s: %d rows" (id_of i)
             (List.length rows))
  done;
  (!errors, !first)

let wait_child pid =
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED 0 -> true
  | _ -> false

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

let fork_child f =
  flush stdout;
  match Unix.fork () with
  | 0 ->
      let code = try f (); 0 with _ -> 1 in
      Unix._exit code
  | pid -> pid

let () =
  let dir = temp_dir "duck83" in
  let path = Filename.concat dir "fork.duck" in
  let db0 = D.open_db () in
  die (D.create_table db0 "defs" [ "id"; "body" ]);
  die (D.create_index db0 "defs" "id");
  for i = 1 to nrows do
    die (D.insert db0 "defs" [ D.Text (id_of i); D.Text (body_of i) ])
  done;
  die (D.save db0 path);
  check "base file built" ((Unix.stat path).Unix.st_size > 5_000_000);

  (* ---- 1) parent + 4 children hammer inherited snap_fd ---- *)
  let db = die (D.load path) in
  (* open snap_fd in the parent before forking *)
  let warm = die (D.lookup_by db "defs" "id" (D.Text (id_of 1))) in
  check "warm lookup before fork" (List.length warm = 1);
  flush stdout;
  let children =
    List.init 4 (fun c ->
        match Unix.fork () with
        | 0 ->
            let errors, first =
              try hammer db (c + 1) 2000
              with exn -> (1, Printexc.to_string exn)
            in
            let oc =
              open_out
                (Filename.concat dir
                   (Printf.sprintf "child%d.txt" c))
            in
            Printf.fprintf oc "%d %s\n" errors first;
            close_out oc;
            Unix._exit (if errors = 0 then 0 else 1)
        | pid -> pid)
  in
  let parent_errors, parent_first = hammer db 99 2000 in
  let child_ok = List.map wait_child children in
  let child_errors =
    List.init 4 (fun c ->
        let ic =
          open_in
            (Filename.concat dir (Printf.sprintf "child%d.txt" c))
        in
        let line = input_line ic in
        close_in ic;
        Printf.printf "info child%d: %s\n%!" c line;
        int_of_string (List.hd (String.split_on_char ' ' line)))
  in
  Printf.printf "info parent errors=%d %s\n%!" parent_errors
    parent_first;
  let total_errors =
    parent_errors + List.fold_left ( + ) 0 child_errors
  in
  check
    (Printf.sprintf
       "fork hammer: 5 processes x 2000 lookups, %d errors"
       total_errors)
    (total_errors = 0 && List.for_all Fun.id child_ok);


  (* ---- 2) explicit after_fork / drop_snap_fd ---- *)
  let pid =
    fork_child (fun () ->
        D.after_fork db;
        let errors, _ = hammer db 7 500 in
        if errors > 0 then exit 1)
  in
  let parent_errors, _ = hammer db 8 500 in
  check "explicit after_fork child + parent hammer clean"
    (parent_errors = 0 && wait_child pid);
  D.after_fork db;
  check "after_fork in owner process is a no-op"
    (List.length (die (D.lookup_by db "defs" "id" (D.Text (id_of 42))))
     = 1);
  D.drop_snap_fd db;
  (match D.lookup_by db "defs" "id" (D.Text (id_of 43)) with
   | Ok [ [ D.Text _; D.Text body ] ] ->
       check "drop_snap_fd then lookup reopens" (body = body_of 43)
   | _ -> check "drop_snap_fd then lookup reopens" false);
  (* grandchild: pid check fires at every fork generation *)
  let pid =
    fork_child (fun () ->
        let gpid =
          fork_child (fun () ->
              let errors, _ = hammer db 21 500 in
              if errors > 0 then exit 1)
        in
        let errors, _ = hammer db 22 500 in
        if errors > 0 || not (wait_child gpid) then exit 1)
  in
  let parent_errors, _ = hammer db 23 500 in
  check "child + grandchild + parent hammer clean"
    (parent_errors = 0 && wait_child pid);

  (* ---- 3) fork child appends; parent save refuses
          (phase-274 stale-base guard supersedes the
          phase-82 last-rename-wins bound: the child's
          acked appended row survives, the stale parent
          save is refused classified, file whole) ---- *)
  let path = Filename.concat dir "append.duck" in
  copy_file (Filename.concat dir "fork.duck") path;
  let adb = die (D.load path) in
  ignore (die (D.lookup_by adb "defs" "id" (D.Text (id_of 1))));
  let pid =
    fork_child (fun () ->
        die
          (D.insert adb "defs"
             [ D.Text (id_of 4001); D.Text (body_of 4001) ]);
        die (D.save adb path))
  in
  check "fork child append save ok" (wait_child pid);
  die
    (D.insert adb "defs" [ D.Text (id_of 4002); D.Text (body_of 4002) ]);
  check "parent save after child append refuses stale base"
    (match D.save adb path with
     | Error e -> contains e "replaced under us"
     | Ok () -> false);
  (match D.load path with
   | Ok vdb ->
       check
         "file whole: child row in, stale parent row absent"
         (die (D.lookup_by vdb "defs" "id" (D.Text (id_of 4002)))
          = []
         && List.length
              (die (D.lookup_by vdb "defs" "id" (D.Text (id_of 4001))))
            = 1
         && List.length (die (D.select_all vdb "defs")) = 4001)
   | Error _ ->
       check
         "file whole: child row in, stale parent row absent"
         false);

  (* ---- 4) fork child compacts; parent reads old snapshot,
          parent save refuses, file whole ---- *)
  let path = Filename.concat dir "compact.duck" in
  copy_file (Filename.concat dir "fork.duck") path;
  let cdb = die (D.load path) in
  ignore (die (D.lookup_by cdb "defs" "id" (D.Text (id_of 1))));
  let pid =
    fork_child (fun () ->
        die
          (D.insert cdb "defs"
             [ D.Text (id_of 4001); D.Text (body_of 4001) ]);
        die (D.compact cdb path))
  in
  check "fork child compact ok" (wait_child pid);
  (match D.lookup_by cdb "defs" "id" (D.Text (id_of 123)) with
   | Ok [ [ D.Text _; D.Text body ] ] ->
       check "parent still reads its snapshot after child compact"
         (body = body_of 123)
   | _ ->
       check "parent still reads its snapshot after child compact"
         false);
  die
    (D.insert cdb "defs" [ D.Text (id_of 4002); D.Text (body_of 4002) ]);
  (match D.save cdb path with
   | Error msg ->
       check "parent save after child compact refuses explicitly"
         (contains msg "changed under us"
         || contains msg "replaced under us"
         || contains msg "concurrent writer")
   | Ok () ->
       check "parent save after child compact refuses explicitly"
         false);
  (match D.load path with
   | Ok vdb ->
       check "compacted file whole with child row"
         (List.length
            (die (D.lookup_by vdb "defs" "id" (D.Text (id_of 4001))))
          = 1
         && List.length (die (D.select_all vdb "defs")) = 4001)
   | Error _ -> check "compacted file whole with child row" false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
