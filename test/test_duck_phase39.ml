(* Phase 39: packed full-row lookup cost.  DUCKDB7
   snapshots: the directory chunk table is per 256-byte
   sub-chunk (DUCKDB6 was 2048), the verified-chunk cache
   cap is entry/arena bounded instead of 512 entries, and
   batch packed fetches coalesce offset-sorted sub-chunk
   ranges into span reads verifying each needed sub-chunk
   in full (gap sub-chunks read, not verified).  DUCKDB6
   fixture loads, batch-reads at 2048-byte chunks, syncs
   and upgrades on first save keeping .bak-fmt6; DUCKDB8
   magic is refused explicitly.  Corruption semantics:
   touched sub-chunk / index block errors, untouched
   answers, metadata answers without touching row bytes.
   Synthetic data only, isolated temp dirs. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e
let int_cell i = Duck_db.Int (Int64.of_int i)

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let hex_decode s =
  let n = String.length s / 2 in
  String.init n (fun i ->
      Char.chr (int_of_string ("0x" ^ String.sub s (2 * i) 2)))

(* Phase-38 DUCKDB6 file: t(id,name,data), indexes id+name,
   100 rows + one journal-appended row id=1000. *)
let v6_hex =
  "4455434b4442360a000000054800000001e9202d998a2eccb200000084470000000000000f9500000001000000017400"
  ^ "000003000000026964000000046e616d650000000464617461000000640000000100000000000000a900000633000000"
  ^ "6400000001a38317966477835e00000002000000017400000002696400000000000006e80000032f0000000174000000"
  ^ "046e616d650000000000000a2300000566a5bb85e7d02e6b75000006335300000064090100156e616d6530100a010115"
  ^ "6e616d653111780b0102156e616d65321278780c0103156e616d6533137878780d0104156e616d653414787878780e01"
  ^ "05156e616d65351578787878780f0106156e616d653616787878787878100107156e616d653017787878787878781101"
  ^ "08156e616d6531187878787878787878120109156e616d65321978787878787878787813010a156e616d65331a787878"
  ^ "7878787878787814010b156e616d65341b787878787878787878787815010c156e616d65351c78787878787878787878"
  ^ "787809010d156e616d6536100a010e156e616d653011780b010f156e616d65311278780c0110156e616d653213787878"
  ^ "0d0111156e616d653314787878780e0112156e616d65341578787878780f0113156e616d653516787878787878100114"
  ^ "156e616d65361778787878787878110115156e616d6530187878787878787878120116156e616d653119787878787878"
  ^ "787878130117156e616d65321a78787878787878787878140118156e616d65331b787878787878787878787815011915"
  ^ "6e616d65341c78787878787878787878787809011a156e616d6535100a011b156e616d653611780b011c156e616d6530"
  ^ "1278780c011d156e616d6531137878780d011e156e616d653214787878780e011f156e616d65331578787878780f0120"
  ^ "156e616d653416787878787878100121156e616d65351778787878787878110122156e616d6536187878787878787878"
  ^ "120123156e616d653019787878787878787878130124156e616d65311a78787878787878787878140125156e616d6532"
  ^ "1b7878787878787878787878150126156e616d65331c787878787878787878787878090127156e616d6534100a012815"
  ^ "6e616d653511780b0129156e616d65361278780c012a156e616d6530137878780d012b156e616d653114787878780e01"
  ^ "2c156e616d65321578787878780f012d156e616d65331678787878787810012e156e616d653417787878787878781101"
  ^ "2f156e616d6535187878787878787878120130156e616d653619787878787878787878130131156e616d65301a787878"
  ^ "78787878787878140132156e616d65311b7878787878787878787878150133156e616d65321c78787878787878787878"
  ^ "7878090134156e616d6533100a0135156e616d653411780b0136156e616d65351278780c0137156e616d653613787878"
  ^ "0d0138156e616d653014787878780e0139156e616d65311578787878780f013a156e616d65321678787878787810013b"
  ^ "156e616d6533177878787878787811013c156e616d653418787878787878787812013d156e616d653519787878787878"
  ^ "78787813013e156e616d65361a7878787878787878787814013f156e616d65301b787878787878787878787815014015"
  ^ "6e616d65311c787878787878787878787878090141156e616d6532100a0142156e616d653311780b0143156e616d6534"
  ^ "1278780c0144156e616d6535137878780d0145156e616d653614787878780e0146156e616d65301578787878780f0147"
  ^ "156e616d653116787878787878100148156e616d65321778787878787878110149156e616d6533187878787878787878"
  ^ "12014a156e616d65341978787878787878787813014b156e616d65351a7878787878787878787814014c156e616d6536"
  ^ "1b787878787878787878787815014d156e616d65301c78787878787878787878787809014e156e616d6531100a014f15"
  ^ "6e616d653211780b0150156e616d65331278780c0151156e616d6534137878780d0152156e616d653514787878780e01"
  ^ "53156e616d65361578787878780f0154156e616d653016787878787878100155156e616d653117787878787878781101"
  ^ "56156e616d6532187878787878787878120157156e616d653319787878787878787878130158156e616d65341a787878"
  ^ "78787878787878140159156e616d65351b787878787878787878787815015a156e616d65361c78787878787878787878"
  ^ "787809015b156e616d6530100a015c156e616d653111780b015d156e616d65321278780c015e156e616d653313787878"
  ^ "0d015f156e616d653414787878780e0160156e616d65351578787878780f0161156e616d653616787878787878100162"
  ^ "156e616d65301778787878787878110163156e616d6531187878787878787878a38317966477835e0000032f50000000"
  ^ "0174000000026964000000640000020000000001000000140000000274672b67760c64f64d28f8cb69d2d24001000163"
  ^ "00000044000002ebda691623dba790330000006407060606060606060606060606060606070606060606060606060606"
  ^ "060606060706060606060606060606060606060607060606060606060606060606060606080707070707070707070707"
  ^ "0707070708070707070707070707070707070707080707070a00b3010915100a02140a15110a04160b15120a06180c15"
  ^ "130a081a0d15140a0a1c0e15150a0c1e0f15160a0e201015170a10221115180a12241215190a142613151a0a16281415"
  ^ "1b0a182a15151c0a1a2c0915100a1c140a15110a1e160b15120a20a4030c15130a221a0d15140a241c0e15150a261e0f"
  ^ "15160a28201015170a2a221115180a2c241215190a2e2613151a0a302814151b0a322a15151c0a342c0915100a36140a"
  ^ "15110a38160b15120a3a180c15130a3c1a0d15140a3e1c0e15150a409e050f15160a42201015170a44221115180a4624"
  ^ "1215190a482613151a0a4a2814151b0a4c2a15151c0a4e2c0915100a50140a15110a52160b15120a54180c15130a561a"
  ^ "0d15140a581c0e15150a5a1e0f15160a5c201015170a5e221115180a60a1071215190a622613151a0a642814151b0a66"
  ^ "2a15151c0a682c0915100a6a140a15110a6c160b15120a6e180c15130a701a0d15140a721c0e15150a741e0f15160a76"
  ^ "201015170a78221115180a7a241215190a7c2613151a0a7e2814151b0a8001ad0915151c0a82012c0915100a8401140a"
  ^ "15110a8601160b15120a8801180c15130a8a011a0d15140a8c011c0e15150a8e011e0f15160a9001201015170a920122"
  ^ "1115180a9401241215190a96012613151a0a98012814151b0a9a012a15151c0a9c012c0915100a9e01140a15110aa001"
  ^ "a80b0b15120aa201180c15130aa4011a0d15140aa6011c0e15150aa8011e0f15160aaa01201015170aac01221115180a"
  ^ "ae01241215190ab0012613151a0ab2012814151b0ab4012a15151c0ab6012c0915100ab801140a15110aba01160b1512"
  ^ "0abc01180c15130abe011a0d15140ac0019f0d0e15150ac2011e0f15160ac401201015170ac60122111518af15ecae69"
  ^ "203cd000000566500000000174000000046e616d650000006400000200000000010000001c0000000225a79f5c1256a0"
  ^ "c41958708db32175ae156e616d6530156e616d65360000004e00000518fec2250130da7c42000000640c0c0c0c0c0c0c"
  ^ "0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c"
  ^ "0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c156e61"
  ^ "6d6530b30109010010156e616d6530b60110010717156e616d6530fe010a010e11156e616d6530c40111011518156e61"
  ^ "6d6530f2010b011c12156e616d6530d20112012319156e616d6530e6010c012a13156e616d6530e0011301311a156e61"
  ^ "6d6530da010d013814156e616d6530ee0114013f1b156e616d6530ce010e014615156e616d6530fc0115014d1c156e61"
  ^ "6d6530c2010f015416156e616d65308a0209015b10156e616d6530b60110016217156e616d653181180a010111156e61"
  ^ "6d65319f0211010818156e616d6531f2010b010f12156e616d6531d20112011619156e616d6531e6010c011d13156e61"
  ^ "6d6531e0011301241a156e616d6531da010d012b14156e616d6531ee011401321b156e616d6531ce010e013915156e61"
  ^ "6d6531fc011501401c156e616d6531c2010f014716156e616d65318a0209014e10156e616d6531b60110015517156e61"
  ^ "6d6531fe010a015c11156e616d6531c40111016318156e616d65328d180b010212156e616d6532d20112010919156e61"
  ^ "6d6532a4030c011013156e616d6532e0011301171a156e616d6532da010d011e14156e616d6532ee011401251b156e61"
  ^ "6d6532ce010e012c15156e616d6532fc011501331c156e616d6532c2010f013a16156e616d65328a0209014110156e61"
  ^ "6d6532b60110014817156e616d6532fe010a014f11156e616d6532c40111015618156e616d6532f2010b015d12156e61"
  ^ "6d6533c7160c010313156e616d6533e00113010a1a156e616d6533da010d011114156e616d6533ee011401181b156e61"
  ^ "6d65338f050e011f15156e616d6533fc011501261c156e616d6533c2010f012d16156e616d65338a0209013410156e61"
  ^ "6d6533b60110013b17156e616d6533fe010a014211156e616d6533c40111014918156e616d6533f2010b015012156e61"
  ^ "6d6533d20112015719156e616d6533e6010c015e13156e616d6534c5160d010414156e616d6534ee0114010b1b156e61"
  ^ "6d6534ce010e011215156e616d6534fc011501191c156e616d6534c2010f012016156e616d65348a0209012710156e61"
  ^ "6d6534fe0610012e17156e616d6534fe010a013511156e616d6534c40111013c18156e616d6534f2010b014312156e61"
  ^ "6d6534d20112014a19156e616d6534e6010c015113156e616d6534e0011301581a156e616d6534da010d015f14156e61"
  ^ "6d6535c3160e010515156e616d6535fc0115010c1c156e616d6535c2010f011316156e616d65358a0209011a10156e61"
  ^ "6d6535b60110012117156e616d6535fe010a012811156e616d6535c40111012f18156e616d6535f2010b013612156e61"
  ^ "6d6535f10812013d19156e616d6535e6010c014413156e616d6535e00113014b1a156e616d6535da010d015214156e61"
  ^ "6d6535ee011401591b156e616d6535ce010e016015156e616d6536c1160f010616156e616d65368a0209010d10156e61"
  ^ "6d6536b60110011417156e616d6536fe010a011b11156e616d6536c40111012218156e616d6536f2010b012912156e61"
  ^ "6d6536d20112013019156e616d6536e6010c013713156e616d6536e00113013e1a156e616d6536da010d014514156e61"
  ^ "6d6536e80a14014c1b156e616d6536ce010e015315156e616d6536fc0115015a1c156e616d6536c2010f016116da51a5"
  ^ "02c8f27b2200000022490000000174000000030100000000000003e802000000047461696c020000000179a299b9b4c0"
  ^ "11f399"

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    if i + m > n then false
    else if String.sub hay i m = needle then true
    else go (i + 1)
  in
  m = 0 || go 0

let segment_marker mode table =
  let len = String.length table in
  String.make 1 mode
  ^ String.init 4 (fun i ->
        Char.chr ((len lsr (8 * (3 - i))) land 0xff))
  ^ table

let flip_byte path pos =
  let data = Bytes.of_string (read_file path) in
  Bytes.set data pos
    (Char.chr (Char.code (Bytes.get data pos) lxor 0xff));
  write_file path (Bytes.unsafe_to_string data)

let find_sub hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    if i + m > n then -1
    else if String.sub hay i m = needle then i
    else go (i + 1)
  in
  go 0

let () =
  let dir = temp_dir "duck_phase39" in
  (* ---- DAG-shaped small-row tables: packed, DUCKDB7 ---- *)
  let path = Filename.concat dir "dag.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs"
         [ "def_id"; "name"; "hash"; "sig_hash" ]);
  die (Duck_db.create_table db "edges" [ "src_id"; "dst_id"; "kind" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "edges" "dst_id");
  let n_defs = 4000 in
  for i = 0 to n_defs - 1 do
    die (Duck_db.insert db "defs"
           [ int_cell i;
             Text ("def_" ^ string_of_int i);
             Text ("h" ^ string_of_int i);
             Text ("s" ^ string_of_int i) ])
  done;
  for i = 1 to n_defs - 1 do
    die (Duck_db.insert db "edges"
           [ int_cell i; int_cell (i - 1); Text "call" ])
  done;
  die (Duck_db.save db path);
  let bytes = read_file path in
  check "saved file is DUCKDB7"
    (String.sub bytes 0 8 = "DUCKDB7\n");
  check "defs/edges indexes are packed 'P'"
    (contains bytes (segment_marker 'P' "defs")
     && contains bytes (segment_marker 'P' "edges")
     && not (contains bytes (segment_marker 'U' "defs")));
  let db = die (Duck_db.load path) in
  check "packed single lookup at sub-chunk boundaries"
    (List.for_all
       (fun i ->
         match die (Duck_db.lookup_by db "defs" "def_id"
                      (int_cell i)) with
         | [ [ Duck_db.Int id; _; _; _ ] ] ->
             id = Int64.of_int i
         | _ -> false)
       [ 0; 1; 15; 16; 17; 511; 512; 3999 ]);
  check "packed hash lookup (text key)"
    (match die (Duck_db.lookup_by db "defs" "hash" (Text "h777")) with
     | [ [ Duck_db.Int 777L; _; _; _ ] ] -> true
     | _ -> false);
  (* scattered single lookups over >512 distinct sub-chunks,
     then a repeat pass: cache-cap churn must not corrupt
     or lose rows *)
  let scattered =
    List.init 1000 (fun i -> (i * 2654435761 + 97) mod n_defs)
  in
  let pass () =
    List.fold_left
      (fun acc i ->
        match die (Duck_db.lookup_by db "defs" "def_id"
                     (int_cell i)) with
        | [ [ Duck_db.Int id; _; _; _ ] ] ->
            acc + Int64.to_int id
        | _ -> -1)
      0 scattered
  in
  let expect = List.fold_left ( + ) 0 scattered in
  check "scattered packed lookups past old cache cap"
    (pass () = expect);
  check "repeat scattered pass identical (chunk cache)"
    (pass () = expect);
  check "packed batch lookup order/duplicates/missing"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 3; int_cell 3999; int_cell 3;
                    int_cell 5000; int_cell 0 ]) with
     | [ [ [ Duck_db.Int 3L; _; _; _ ] ];
         [ [ Duck_db.Int 3999L; _; _; _ ] ];
         [ [ Duck_db.Int 3L; _; _; _ ] ]; [];
         [ [ Duck_db.Int 0L; _; _; _ ] ] ] -> true
     | _ -> false);
  check "packed batch scattered 1000 exact"
    (let rows =
       die (Duck_db.lookup_many_by db "defs" "def_id"
              (List.map int_cell scattered))
     in
     List.fold_left
       (fun acc rs ->
         match rs with
         | [ [ Duck_db.Int id; _; _; _ ] ] ->
             acc + Int64.to_int id
         | _ -> -1)
       0 rows
     = expect);
  check "packed batch repeat identical (span re-read)"
    (die (Duck_db.lookup_many_by db "defs" "def_id"
            [ int_cell 10; int_cell 2000; int_cell 10 ])
     = die (Duck_db.lookup_many_by db "defs" "def_id"
              [ int_cell 10; int_cell 2000; int_cell 10 ]));
  (* saving process / materialized table: no [snap] on the
     live table, packed fetch resolves via the registry
     (phase 38 raised "packed row without snapshot") *)
  let live_path = Filename.concat dir "live.duck" in
  let live = Duck_db.open_db () in
  die (Duck_db.create_table live "t" [ "id"; "v" ]);
  die (Duck_db.create_index live "t" "id");
  for i = 0 to 999 do
    die (Duck_db.insert live "t"
           [ int_cell i; Text ("v" ^ string_of_int i) ])
  done;
  die (Duck_db.save live live_path);
  check "packed lookup after save in same process"
    (die (Duck_db.lookup_by live "t" "id" (int_cell 777))
     = [ [ int_cell 777; Text "v777" ] ]);
  check "packed batch after save in same process"
    (die (Duck_db.lookup_many_by live "t" "id"
            [ int_cell 1; int_cell 999 ])
     = [ [ [ int_cell 1; Text "v1" ] ];
         [ [ int_cell 999; Text "v999" ] ] ]);
  ignore (die (Duck_db.select_all db "defs"));
  check "packed lookup after materialize"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 1234)) with
     | [ [ Duck_db.Int 1234L; _; _; _ ] ] -> true
     | _ -> false);
  check "packed batch metadata"
    (match die (Duck_db.lookup_many_meta_by db "edges" "dst_id"
                  [ int_cell 0; int_cell 1 ]) with
     | [ [ _ ]; [ _ ] ] -> true
     | _ -> false);
  (* ---- row spanning many sub-chunks, small average ---- *)
  let path5 = Filename.concat dir "span.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "s" [ "id"; "body" ]);
  die (Duck_db.create_index db "s" "id");
  for i = 0 to 199 do
    die (Duck_db.insert db "s"
           [ int_cell i;
             Text (if i = 100 then String.make 3000 'q'
                   else "x") ])
  done;
  die (Duck_db.save db path5);
  check "span table is packed"
    (contains (read_file path5) (segment_marker 'P' "s"));
  let db = die (Duck_db.load path5) in
  check "sub-chunk-spanning row single fetch verified"
    (match die (Duck_db.lookup_by db "s" "id" (int_cell 100)) with
     | [ [ Duck_db.Int 100L; Text body ] ] ->
         String.length body = 3000
     | _ -> false);
  check "sub-chunk-spanning row batch fetch verified"
    (match die (Duck_db.lookup_many_by db "s" "id"
                  [ int_cell 199; int_cell 100; int_cell 0;
                    int_cell 100 ]) with
     | [ [ [ Duck_db.Int 199L; Text "x" ] ];
         [ [ Duck_db.Int 100L; Text body ] ];
         [ [ Duck_db.Int 0L; Text "x" ] ];
         [ [ Duck_db.Int 100L; Text body2 ] ] ] ->
         String.length body = 3000
         && String.length body2 = 3000
     | _ -> false);
  (* ---- corruption: needed sub-chunk vs gap/untouched ---- *)
  let cpath = Filename.concat dir "corrupt.duck" in
  write_file cpath (read_file path);
  let data = read_file cpath in
  let name_pos = find_sub data "def_1234" in
  check "corruption target located" (name_pos > 0);
  flip_byte cpath (name_pos + 4);
  let db = die (Duck_db.load cpath) in
  check "metadata answer survives row corruption"
    (match die (Duck_db.lookup_meta_by db "defs" "hash"
                  (Text "h1234")) with
     | [ _ ] -> true
     | _ -> false);
  check "touched sub-chunk corruption errors (single)"
    (is_error (Duck_db.lookup_by db "defs" "def_id"
                 (int_cell 1234)));
  check "touched sub-chunk corruption errors (batch)"
    (is_error (Duck_db.lookup_many_by db "defs" "def_id"
                 [ int_cell 10; int_cell 1234 ]));
  check "untouched sub-chunk still answers"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 10)) with
     | [ [ Duck_db.Int 10L; _; _; _ ] ] -> true
     | _ -> false);
  (* gap sub-chunk inside a coalesced batch span is read
     but not verified: corrupt def_50, batch def_0+def_100
     (span covers the gap) still answers, while touching
     def_50 itself errors *)
  let gpath = Filename.concat dir "gap.duck" in
  write_file gpath (read_file path);
  let gdata = read_file gpath in
  let gap_pos = find_sub gdata "def_50" in
  check "gap corruption target located" (gap_pos > 0);
  flip_byte gpath (gap_pos + 4);
  let db = die (Duck_db.load gpath) in
  check "batch over corrupt gap sub-chunk answers"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 0; int_cell 100 ]) with
     | [ [ [ Duck_db.Int 0L; _; _; _ ] ];
         [ [ Duck_db.Int 100L; _; _; _ ] ] ] -> true
     | _ -> false);
  check "corrupt gap row itself errors when touched"
    (is_error (Duck_db.lookup_by db "defs" "def_id"
                 (int_cell 50)));
  (* ---- large-row table keeps 'U' ---- *)
  let path2 = Filename.concat dir "big.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "sections" [ "def_id"; "body" ]);
  die (Duck_db.create_index db "sections" "def_id");
  for i = 0 to 99 do
    die (Duck_db.insert db "sections"
           [ int_cell i; Text (String.make 3000 'y') ])
  done;
  die (Duck_db.save db path2);
  let bytes2 = read_file path2 in
  check "large-row table keeps 'U' segment"
    (contains bytes2 (segment_marker 'U' "sections")
     && not (contains bytes2 (segment_marker 'P' "sections")));
  let db = die (Duck_db.load path2) in
  check "large-row batch lookup intact"
    (match die (Duck_db.lookup_many_by db "sections" "def_id"
                  [ int_cell 55; int_cell 56 ]) with
     | [ [ [ Duck_db.Int 55L; Text body ] ];
         [ [ Duck_db.Int 56L; Text body2 ] ] ] ->
         String.length body = 3000
         && String.length body2 = 3000
     | _ -> false);
  (* ---- empty table index ---- *)
  let path6 = Filename.concat dir "empty.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "e" [ "id"; "v" ]);
  die (Duck_db.create_index db "e" "id");
  die (Duck_db.save db path6);
  let db = die (Duck_db.load path6) in
  check "empty packed index lookup"
    (die (Duck_db.lookup_by db "e" "id" (int_cell 1)) = []
     && die (Duck_db.lookup_many_by db "e" "id" [ int_cell 1 ])
        = [ [] ]);
  (* ---- DUCKDB6 fixture: load, batch, sync, upgrade ---- *)
  let v6path = Filename.concat dir "v6.duck" in
  write_file v6path (hex_decode v6_hex);
  let db = die (Duck_db.load v6path) in
  check "DUCKDB6 fixture loads with journal row"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 1000)) with
     | [ [ Duck_db.Int 1000L; Text "tail"; Text "y" ] ] -> true
     | _ -> false);
  check "DUCKDB6 packed batch at 2048-byte chunks"
    (match die (Duck_db.lookup_many_by db "t" "id"
                  [ int_cell 99; int_cell 0; int_cell 99;
                    int_cell 5000 ]) with
     | [ [ [ Duck_db.Int 99L; Text "name1"; Text data ] ];
         [ [ Duck_db.Int 0L; Text "name0"; Text "" ] ];
         [ [ Duck_db.Int 99L; Text "name1"; Text data2 ] ];
         [] ] ->
         String.length data = 8 && data = data2
     | _ -> false);
  check "DUCKDB6 packed metadata"
    (match die (Duck_db.lookup_meta_by db "t" "name"
                  (Text "tail")) with
     | [ m ] ->
         m.Duck_db.meta_cells
         = [ Duck_db.Meta_int 1000L;
             Duck_db.Meta_text_len 4;
             Duck_db.Meta_text_len 1 ]
     | _ -> false);
  let candidates =
    List.init 100 (fun i ->
        [ int_cell i;
          Text ("name" ^ string_of_int (i mod 7));
          Text (String.make (i mod 13) 'x') ])
    @ [ [ int_cell 1000; Text "tail"; Text "y" ] ]
  in
  let change = die (Duck_db.sync_rows db "t" "id" candidates) in
  check "sync on DUCKDB6 sees all rows unchanged"
    (change.Duck_db.unchanged_count = 101
     && change.Duck_db.added_keys = []
     && change.Duck_db.modified_keys = []
     && change.Duck_db.deleted_keys = []);
  die (Duck_db.insert db "t"
         [ int_cell 2000; Text "name1"; Text "new" ]);
  die (Duck_db.save db v6path);
  check "first save upgrades DUCKDB6 to DUCKDB7"
    (String.sub (read_file v6path) 0 8 = "DUCKDB7\n");
  check "upgrade keeps .bak-fmt6 rollback copy"
    (Sys.file_exists (v6path ^ ".bak-fmt6")
     && String.sub (read_file (v6path ^ ".bak-fmt6")) 0 8
        = "DUCKDB6\n");
  let db = die (Duck_db.load (v6path ^ ".bak-fmt6")) in
  check "rollback copy loads as DUCKDB6"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 1000)) with
     | [ [ Duck_db.Int 1000L; _; _ ] ] -> true
     | _ -> false);
  let db = die (Duck_db.load v6path) in
  check "upgraded file answers packed lookup"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 2000)) with
     | [ [ Duck_db.Int 2000L; Text "name1"; Text "new" ] ] ->
         true
     | _ -> false);
  die (Duck_db.insert db "t"
         [ int_cell 2001; Text "name2"; Text "append" ]);
  die (Duck_db.save db v6path);
  let db = die (Duck_db.load v6path) in
  check "journal append on DUCKDB7 replays"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 2001)) with
     | [ [ Duck_db.Int 2001L; _; _ ] ] -> true
     | _ -> false);
  (* ---- newer magic refused ---- *)
  let v8path = Filename.concat dir "v8.duck" in
  let data = Bytes.of_string (read_file path) in
  Bytes.set data 6 '8';
  write_file v8path (Bytes.unsafe_to_string data);
  check "DUCKDB8 magic refused explicitly"
    (is_error (Duck_db.load v8path)
     && read_file v8path = Bytes.unsafe_to_string data);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
