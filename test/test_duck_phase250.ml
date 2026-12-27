(* Phase 250: attack phase249 lagging items (FTS query,
   bulk write+cleanup, journal reload, materialized
   single-key update/delete).  Same synthetic 20000-row
   shape as phase249; bench250 lines are median-of-reps,
   checks are semantic/loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase250.exe *)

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

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck250-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message
let diec = function Ok x -> x | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let bench name reps f =
  let times =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        f ();
        Unix.gettimeofday () -. t0)
  in
  let med = median times in
  Printf.printf "bench250 %s median_ms=%.3f reps=%d min_ms=%.3f\n%!"
    name (med *. 1000.0) reps
    (List.fold_left min max_float times *. 1000.0);
  med

let n_rows = 20000

let body_of i =
  let words =
    [| "database"; "migration"; "compiler"; "cache"; "session";
       "message"; "turn"; "storage"; "index"; "query" |]
  in
  let buf = Buffer.create 192 in
  for k = 0 to 23 do
    Buffer.add_string buf words.((i + k * 3) mod 10);
    Buffer.add_char buf ' '
  done;
  Buffer.add_string buf (Printf.sprintf "row%d" i);
  Buffer.contents buf

let key_of i = Printf.sprintf "k%08d" i

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase250 section present"
    (contains duck_doc "第二百五十阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);

  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  (match D.create_index db "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  (match
     Duck_fts.create_with_tokenizer db "t_fts" "t" "body" "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* ---- FTS: top-k / array postings, order+score pinned ---- *)
  let mgr = Duck_fts.create_manager duck_file in
  let search q limit =
    match Duck_fts.search_weighted mgr db "t_fts" q limit [ 1.0 ] with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let phrase = "\"database cache\"" in
  let hits = search phrase 100 in
  check "fts phrase limit100 count" (List.length hits = 100);
  let hit_key = function
    | _, D.Text k :: _ -> k
    | _ -> "?"
  in
  Printf.printf "bench250 fts top5 %s\n%!"
    (String.concat ","
       (List.filteri (fun i _ -> i < 5) hits
        |> List.map (fun ((score, _) as h) ->
               Printf.sprintf "%s:%.17g" (hit_key h) score)));
  check "fts phrase top1 key"
    (match hits with h :: _ -> hit_key h = key_of 0 | [] -> false);
  check "fts scores non-decreasing (bm25 order)"
    (let rec go = function
       | (a, _) :: ((b, _) :: _ as rest) -> a <= b && go rest
       | _ -> true
     in
     go hits);
  check "fts limit0 empty" (search phrase 0 = []);
  check "fts term count" (List.length (search "database" 100) = 100);
  check "fts AND count"
    (List.length (search "database AND cache" 100) = 100);
  check "fts OR count"
    (List.length (search "database OR cache" 100) = 100);
  check "fts prefix count" (List.length (search "data*" 100) = 100);
  check "fts full-limit count"
    (List.length (search phrase n_rows) = n_rows);
  ignore
    (bench "duck fts manager-reuse phrase limit100" 15 (fun () ->
         ignore (search phrase 100)));
  ignore
    (bench "duck fts manager-reuse term limit100" 15 (fun () ->
         ignore (search "database" 100)));
  ignore
    (bench "duck fts manager-reuse phrase limit20000" 7 (fun () ->
         ignore (search phrase n_rows)));

  (* ---- bulk write 5000 + cleanup (batch delete fast path) ---- *)
  let db = diec (D.load_classified duck_file) in
  ignore
    (bench "duck bulk insert 5000 + save (+cleanup delete+save)" 3
       (fun () ->
         for i = 0 to 4999 do
           must
             (D.insert_classified db "t"
                [ D.Text (Printf.sprintf "x%08d" i);
                  D.Text (body_of i); D.Int (Int64.of_int i) ])
         done;
         must (D.save_classified db duck_file);
         ignore
           (diec
              (D.delete_many_by_key_classified db "t" "id"
                 (List.init 5000
                    (fun i -> D.Text (Printf.sprintf "x%08d" i)))));
         must (D.save_classified db duck_file)));
  check "count restored after bulk cleanup"
    (D.table_row_count db "t" = n_rows);
  (* batch delete with unknown + duplicate ids: zero-mutation
     fallback must keep semantics (known rows deleted once) *)
  for i = 0 to 99 do
    must
      (D.insert_classified db "t"
         [ D.Text (Printf.sprintf "z%08d" i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  let del_keys =
    List.init 100 (fun i -> D.Text (Printf.sprintf "z%08d" i))
    @ [ D.Text "z00000000"; D.Text "no-such-key" ]
  in
  check "batch delete duplicate key rejected"
    (match D.delete_many_by_key_classified db "t" "id" del_keys with
     | Error _ -> D.table_row_count db "t" = n_rows + 100
     | Ok _ -> false);
  check "batch delete unknown key rejected, zero mutation"
    (match
       D.delete_many_by_key_classified db "t" "id"
         (List.init 100
            (fun i -> D.Text (Printf.sprintf "z%08d" i))
          @ [ D.Text "no-such-key" ])
     with
     | Error _ -> D.table_row_count db "t" = n_rows + 100
     | Ok _ -> false);
  ignore
    (diec
       (D.delete_many_by_key_classified db "t" "id"
          (List.init 100
             (fun i -> D.Text (Printf.sprintf "z%08d" i)))));
  must (D.save_classified db duck_file);
  check "batch delete clean count"
    (D.table_row_count db "t" = n_rows);
  check "batch delete removed rows gone"
    (diec (D.lookup_by_classified db "t" "id" (D.Text "z00000042"))
     = []);

  (* ---- churn + reload (journal replay) ---- *)
  let db = diec (D.load_classified duck_file) in
  let churn_t0 = Unix.gettimeofday () in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified db "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified db duck_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified db "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified db duck_file)
  done;
  Printf.printf
    "bench250 overlay churn 2x(2000 insert+save+2000 single-delete+save) wall_ms=%.1f\n%!"
    ((Unix.gettimeofday () -. churn_t0) *. 1000.0);
  check "overlay churn rows restored"
    (D.table_row_count db "t" = n_rows);
  ignore
    (bench "duck reload after churn" 7 (fun () ->
         let db_re = diec (D.load_classified duck_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));
  let db_re = diec (D.load_classified duck_file) in
  check "reload sample cell"
    (match
       diec (D.lookup_by_classified db_re "t" "id" (D.Text (key_of 777)))
     with
     | [ [ D.Text _; D.Text b; D.Int 777L ] ] -> b = body_of 777
     | _ -> false);

  (* ---- materialized single-key update/delete ---- *)
  let db = diec (D.load_classified duck_file) in
  ignore (diec (D.select_all_classified db "t"));
  ignore
    (bench "duck materialized update_by_key x100" 3 (fun () ->
         for i = 0 to 99 do
           ignore
             (diec
                (D.update_by_key_classified db "t" "id"
                   (D.Text (key_of (i * 199 mod n_rows)))
                   (fun row ->
                     match row with
                     | [ id; body; D.Int n ] ->
                         [ id; body; D.Int (Int64.add n 1L) ]
                     | r -> r)))
         done));
  check "materialized update applied"
    (match
       diec (D.lookup_by_classified db "t" "id" (D.Text (key_of 0)))
     with
     | [ [ _; _; D.Int n ] ] -> n >= 1L
     | _ -> false);
  check "materialized delete applied"
    (let before = D.table_row_count db "t" in
     ignore
       (diec
          (D.delete_by_key_classified db "t" "id"
             (D.Text (key_of 19999))));
     D.table_row_count db "t" = before - 1);

  Printf.printf "phase250 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
