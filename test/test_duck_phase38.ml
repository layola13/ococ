(* Phase 38: index-segment slimming for small-row tables.
   DUCKDB6 snapshots: a table whose average row is at
   most 1 KiB and which carries an index gets 'P' packed
   covering segments (u8 entry-length table, Int key /
   Int metadata delta coding between 16-entry restarts,
   no per-entry row checksum) plus a per-segment
   2048-byte chunk lane64 table in the directory; a
   fetched row is verified against the shared chunk
   checksums.  Larger-row tables keep 'U' entries with
   per-row checksums.  DUCKDB5 fixture loads, syncs and
   upgrades on first save keeping .bak-fmt5; DUCKDB7
   magic is refused explicitly.  Corruption semantics:
   touched row chunk / index block errors, untouched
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

(* Phase-37 DUCKDB5 file: t(id,name,data), indexes id+name,
   100 rows + one journal-appended row id=1000. *)
let v5_hex =
  "4455434b4442350a000000054800000001e9202d998a2eccb20000007847000000000000166d00000001000000017400"
  ^ "000003000000026964000000046e616d6500000004646174610000006400000001000000000000009d00000633000000"
  ^ "6400000002000000017400000002696400000000000006dc0000068f0000000174000000046e616d650000000000000d"
  ^ "77000008ea83dcbe978cf83def000006335300000064090100156e616d6530100a0101156e616d653111780b0102156e"
  ^ "616d65321278780c0103156e616d6533137878780d0104156e616d653414787878780e0105156e616d65351578787878"
  ^ "780f0106156e616d653616787878787878100107156e616d65301778787878787878110108156e616d65311878787878"
  ^ "78787878120109156e616d65321978787878787878787813010a156e616d65331a7878787878787878787814010b156e"
  ^ "616d65341b787878787878787878787815010c156e616d65351c78787878787878787878787809010d156e616d653610"
  ^ "0a010e156e616d653011780b010f156e616d65311278780c0110156e616d6532137878780d0111156e616d6533147878"
  ^ "78780e0112156e616d65341578787878780f0113156e616d653516787878787878100114156e616d6536177878787878"
  ^ "7878110115156e616d6530187878787878787878120116156e616d653119787878787878787878130117156e616d6532"
  ^ "1a78787878787878787878140118156e616d65331b7878787878787878787878150119156e616d65341c787878787878"
  ^ "78787878787809011a156e616d6535100a011b156e616d653611780b011c156e616d65301278780c011d156e616d6531"
  ^ "137878780d011e156e616d653214787878780e011f156e616d65331578787878780f0120156e616d6534167878787878"
  ^ "78100121156e616d65351778787878787878110122156e616d6536187878787878787878120123156e616d6530197878"
  ^ "78787878787878130124156e616d65311a78787878787878787878140125156e616d65321b7878787878787878787878"
  ^ "150126156e616d65331c787878787878787878787878090127156e616d6534100a0128156e616d653511780b0129156e"
  ^ "616d65361278780c012a156e616d6530137878780d012b156e616d653114787878780e012c156e616d65321578787878"
  ^ "780f012d156e616d65331678787878787810012e156e616d6534177878787878787811012f156e616d65351878787878"
  ^ "78787878120130156e616d653619787878787878787878130131156e616d65301a78787878787878787878140132156e"
  ^ "616d65311b7878787878787878787878150133156e616d65321c787878787878787878787878090134156e616d653310"
  ^ "0a0135156e616d653411780b0136156e616d65351278780c0137156e616d6536137878780d0138156e616d6530147878"
  ^ "78780e0139156e616d65311578787878780f013a156e616d65321678787878787810013b156e616d6533177878787878"
  ^ "787811013c156e616d653418787878787878787812013d156e616d65351978787878787878787813013e156e616d6536"
  ^ "1a7878787878787878787814013f156e616d65301b7878787878787878787878150140156e616d65311c787878787878"
  ^ "787878787878090141156e616d6532100a0142156e616d653311780b0143156e616d65341278780c0144156e616d6535"
  ^ "137878780d0145156e616d653614787878780e0146156e616d65301578787878780f0147156e616d6531167878787878"
  ^ "78100148156e616d65321778787878787878110149156e616d653318787878787878787812014a156e616d6534197878"
  ^ "7878787878787813014b156e616d65351a7878787878787878787814014c156e616d65361b7878787878787878787878"
  ^ "15014d156e616d65301c78787878787878787878787809014e156e616d6531100a014f156e616d653211780b0150156e"
  ^ "616d65331278780c0151156e616d6534137878780d0152156e616d653514787878780e0153156e616d65361578787878"
  ^ "780f0154156e616d653016787878787878100155156e616d65311778787878787878110156156e616d65321878787878"
  ^ "78787878120157156e616d653319787878787878787878130158156e616d65341a78787878787878787878140159156e"
  ^ "616d65351b787878787878787878787815015a156e616d65361c78787878787878787878787809015b156e616d653010"
  ^ "0a015c156e616d653111780b015d156e616d65321278780c015e156e616d6533137878780d015f156e616d6534147878"
  ^ "78780e0160156e616d65351578787878780f0161156e616d653616787878787878100162156e616d6530177878787878"
  ^ "7878110163156e616d6531187878787878787878a38317966477835e0000068f55000000017400000002696400000064"
  ^ "00000200000000010000001400000002fb891b304f6217350e9936780f140a8e01000163000000440000064b5b6e1a33"
  ^ "f9bdd87e0000006400cc00db00e900f7010501130121012f013d014b01590167017501830191019f01ad01bc01ca01d8"
  ^ "01e601f402020210021e022c023a02480256026402720280028e029d02ab02b902c702d502e302f102ff030d031b0329"
  ^ "0337034503530361036f037e038c039a03a803b603c403d203e003ee03fc040a04180426043404420450045f046d047b"
  ^ "0489049704a504b304c104cf04dd04eb04f905070515052305310540054e055c056a05780586059405a205b005be05cc"
  ^ "05da05e805f6060406120621062f063d0100a701091c83e25b3b75af3e15100101140a3ea1ec77f119fc7e1511010216"
  ^ "0b06be1ef93d7033b615120103180c9c9122020e3b8ada151301041a0d0b8b96313285605e151401051c0e9441f62238"
  ^ "544da6151501061e0f36f336d4d9a2ee461516010720100381a0ca5fbcde201517010822116fb9ab77c83c45ee151801"
  ^ "0924128df1496eb3f437841519010a2613508c1ba19a319d5a151a010b28140389d50f987a3648151b010c2a1554eee6"
  ^ "e373e34896151c010d2c09698f0ae08b3bb43e1510010e140afe24b375dbc37b7e1511010f160b4a40f0dc884088b615"
  ^ "12011098030cd180082ca8d7d5da151301111a0d19bc0628f5fd455e151401121c0e0585449995c5fca6151501131e0f"
  ^ "5e694e20d1c5ab46151601142010e80ae51faaa39f201517011522114d7b4de720bb58ee151801162412d086eb0d037a"
  ^ "7084151901172613004ceb96a794245a151a01182814f3d6585525c4fb48151b01192a158f57ebfda9857796151c011a"
  ^ "2c094ef9055ae048b53e1510011b140a88aec2b477579e7e1511011c160be8ac374f8f5689b61512011d180cfccfe30e"
  ^ "0fe28cda1513011e1a0d4f1692787e0a665e1514011f1c0ed7a17e9de1d3d7a61515012092050fc66a06cac5dffc4615"
  ^ "16012120102fdcc454e212dc2015170122221194e81cb7b5db7fee15180123241274c8f477f398cd84151901242613f5"
  ^ "5cdeec1a6ecf5a151a012528148cc15922c8a7ec48151b01262a15735603781855d296151c01272c0959db6794c59712"
  ^ "3e15100128140a719904840177757e15110129160b7a43e618f1395eb61512012a180ce1b509a55a8ba7da1513012b1a"
  ^ "0d30a2673f6a00835e1514012c1c0e3bd8ce38de37cea61515012d1e0f5c8dbc06aca741461516012e20105479c1673e"
  ^ "693d201517012f2211be820d14235d3aee15180130950712c32cca211e19ce84151901312613edd92487688afe5a151a"
  ^ "01322814d2bc847e7c846948151b01332a155c2fce0681fff196151c01342c09a9a853b23f81533e15100135140aa322"
  ^ "03143234787e15110136160b89d29e24f70227b615120137180c5bfd903cc8f116da151301381a0dbce18d001586645e"
  ^ "151401391c0ec861515cb16449a61515013a1e0f5a82c56abd5ec2461516013b2010d00aebd0a5b492201517013c2211"
  ^ "96e17d88b40781ee1518013d241296e649a066010b841519013e2613d1de7da07a62e95a151a013f28142c3c8a64d7eb"
  ^ "5a48151b0140a10915890ed01f91a83496151c01412c099bb2119a8504e83e15100142140a0860856606e2077e151101"
  ^ "43160ba0a6a75fc4100cb615120144180cd913164b03e951da151301451a0d1141d2075c97195e151401461c0e66e660"
  ^ "c643be48a6151501471e0f9fbd406dab96bf461516014820106ff1a0cc02c7332015170149221142a73247d9fa04ee15"
  ^ "18014a2412d979866a455f64841519014b261328d3fbfa2782405a151a014c28149b165585d0382f48151b014d2a158b"
  ^ "9236c69e879396151c014e2c0965f8ae0a11b8b93e1510014f140a908ce8c6fb76da7e151101509c0b0b44d2ad601608"
  ^ "ddb615120151180cd98e143360e5d8da151301521a0d54fd8b6156a86a5e151401531c0e3d06c8b6160c23a615150154"
  ^ "1e0f51de38af95772046151601552010841b685165836020151701562211dda049f42e466bee1518015724122caa562b"
  ^ "f0e2f184151901582613dd3e4261fe129b5a151a015928144409e7f872dbb048151b015a2a15bf07064fe58bce96151c"
  ^ "015b2c09b0a770cc0438863e1510015c140a05da87d82844117e1511015d160bcc3eb574400642b61512015e180cb914"
  ^ "2ad03c7b23da1513015f1a0d76709ca44a29975e15140160930d0ec84976f4d125faa6151501611e0fc16e697a4b5b55"
  ^ "46151601622010a5d573f8f3390120151701632211337c3a45916996ee15187cb234fdf115633c000008ea5500000001"
  ^ "74000000046e616d650000006400000200000000010000001c000000023ab4727904fff4b0b412d74a2292c6a1156e61"
  ^ "6d6530156e616d65360000004e0000089c8062bcaeb09306180000006400cc00e000f40108011c013001440158016c01"
  ^ "80019401a801bc01d001e401f8020c022002340248025c02700284029802ac02c002d402e802fc031003240338034c03"
  ^ "6003740388039c03b003c403d803ec040004140428043c045004640478048c04a004b404c804dc04f005040518052c05"
  ^ "4005540568057c059005a405b805cc05e005f40608061c063006440658066c0680069406a806bc06d006e406f8070c07"
  ^ "2007340748075c07700784079807ac07c007d407e807fc081008240838084c086008740888156e616d6530a701091c83"
  ^ "e25b3b75af3e010010156e616d6530b601100381a0ca5fbcde20010717156e616d6530fe010afe24b375dbc37b7e010e"
  ^ "11156e616d6530c401114d7b4de720bb58ee011518156e616d6530f2010be8ac374f8f5689b6011c12156e616d6530d2"
  ^ "011274c8f477f398cd84012319156e616d6530e6010ce1b509a55a8ba7da012a13156e616d6530e00113edd92487688a"
  ^ "fe5a01311a156e616d6530da010dbce18d001586645e013814156e616d6530ee01142c3c8a64d7eb5a48013f1b156e61"
  ^ "6d6530ce010e66e660c643be48a6014615156e616d6530fc01158b9236c69e879396014d1c156e616d6530c2010f51de"
  ^ "38af95772046015416156e616d65308a0209b0a770cc0438863e015b10156e616d6530b60110a5d573f8f33901200162"
  ^ "17156e616d653181180a3ea1ec77f119fc7e010111156e616d65319302116fb9ab77c83c45ee010818156e616d6531f2"
  ^ "010b4a40f0dc884088b6010f12156e616d6531d20112d086eb0d037a7084011619156e616d6531e6010cfccfe30e0fe2"
  ^ "8cda011d13156e616d6531e00113f55cdeec1a6ecf5a01241a156e616d6531da010d30a2673f6a00835e012b14156e61"
  ^ "6d6531ee0114d2bc847e7c84694801321b156e616d6531ce010ec861515cb16449a6013915156e616d6531fc0115890e"
  ^ "d01f91a8349601401c156e616d6531c2010f9fbd406dab96bf46014716156e616d65318a020965f8ae0a11b8b93e014e"
  ^ "10156e616d6531b60110841b685165836020015517156e616d6531fe010a05da87d82844117e015c11156e616d6531c4"
  ^ "0111337c3a45916996ee016318156e616d65328d180b06be1ef93d7033b6010212156e616d6532d201128df1496eb3f4"
  ^ "3784010919156e616d653298030cd180082ca8d7d5da011013156e616d6532e00113004ceb96a794245a01171a156e61"
  ^ "6d6532da010d4f1692787e0a665e011e14156e616d6532ee01148cc15922c8a7ec4801251b156e616d6532ce010e3bd8"
  ^ "ce38de37cea6012c15156e616d6532fc01155c2fce0681fff19601331c156e616d6532c2010f5a82c56abd5ec246013a"
  ^ "16156e616d65328a02099bb2119a8504e83e014110156e616d6532b601106ff1a0cc02c73320014817156e616d6532fe"
  ^ "010a908ce8c6fb76da7e014f11156e616d6532c40111dda049f42e466bee015618156e616d6532f2010bcc3eb5744006"
  ^ "42b6015d12156e616d6533c7160c9c9122020e3b8ada010313156e616d6533e00113508c1ba19a319d5a010a1a156e61"
  ^ "6d6533da010d19bc0628f5fd455e011114156e616d6533ee0114f3d6585525c4fb4801181b156e616d653383050ed7a1"
  ^ "7e9de1d3d7a6011f15156e616d6533fc0115735603781855d29601261c156e616d6533c2010f5c8dbc06aca74146012d"
  ^ "16156e616d65338a0209a9a853b23f81533e013410156e616d6533b60110d00aebd0a5b49220013b17156e616d6533fe"
  ^ "010a0860856606e2077e014211156e616d6533c4011142a73247d9fa04ee014918156e616d6533f2010b44d2ad601608"
  ^ "ddb6015012156e616d6533d201122caa562bf0e2f184015719156e616d6533e6010cb9142ad03c7b23da015e13156e61"
  ^ "6d6534c5160d0b8b96313285605e010414156e616d6534ee01140389d50f987a3648010b1b156e616d6534ce010e0585"
  ^ "449995c5fca6011215156e616d6534fc01158f57ebfda985779601191c156e616d6534c2010fc66a06cac5dffc460120"
  ^ "16156e616d65348a020959db6794c597123e012710156e616d6534f206105479c1673e693d20012e17156e616d6534fe"
  ^ "010aa32203143234787e013511156e616d6534c4011196e17d88b40781ee013c18156e616d6534f2010ba0a6a75fc410"
  ^ "0cb6014312156e616d6534d20112d979866a455f6484014a19156e616d6534e6010cd98e143360e5d8da015113156e61"
  ^ "6d6534e00113dd3e4261fe129b5a01581a156e616d6534da010d76709ca44a29975e015f14156e616d6535c3160e9441"
  ^ "f62238544da6010515156e616d6535fc011554eee6e373e34896010c1c156e616d6535c2010f5e694e20d1c5ab460113"
  ^ "16156e616d65358a02094ef9055ae048b53e011a10156e616d6535b601102fdcc454e212dc20012117156e616d6535fe"
  ^ "010a719904840177757e012811156e616d6535c40111be820d14235d3aee012f18156e616d6535f2010b89d29e24f702"
  ^ "27b6013612156e616d6535e5081296e649a066010b84013d19156e616d6535e6010cd913164b03e951da014413156e61"
  ^ "6d6535e0011328d3fbfa2782405a014b1a156e616d6535da010d54fd8b6156a86a5e015214156e616d6535ee01144409"
  ^ "e7f872dbb04801591b156e616d6535ce010ec84976f4d125faa6016015156e616d6536c1160f36f336d4d9a2ee460106"
  ^ "16156e616d65368a0209698f0ae08b3bb43e010d10156e616d6536b60110e80ae51faaa39f20011417156e616d6536fe"
  ^ "010a88aec2b477579e7e011b11156e616d6536c4011194e81cb7b5db7fee012218156e616d6536f2010b7a43e618f139"
  ^ "5eb6012912156e616d6536d20112c32cca211e19ce84013019156e616d6536e6010c5bfd903cc8f116da013713156e61"
  ^ "6d6536e00113d1de7da07a62e95a013e1a156e616d6536da010d1141d2075c97195e014514156e616d6536dc0a149b16"
  ^ "5585d0382f48014c1b156e616d6536ce010e3d06c8b6160c23a6015315156e616d6536fc0115bf07064fe58bce96015a"
  ^ "1c156e616d6536c2010fc16e697a4b5b55460161162c8a642c7cbcf3e800000026490000000174000000030100000000"
  ^ "000003e802000000056e616d653302000000047461696ca105d27b2cfcf60f"

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    if i + m > n then false
    else if String.sub hay i m = needle then true
    else go (i + 1)
  in
  m = 0 || go 0

(* index payload marker: mode char + u32be table-name
   length + table name *)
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
  let dir = temp_dir "duck_phase38" in
  (* ---- DAG-shaped small-row tables: packed segments ---- *)
  let path = Filename.concat dir "dag.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs"
         [ "def_id"; "name"; "hash"; "sig_hash" ]);
  die (Duck_db.create_table db "edges" [ "src_id"; "dst_id"; "kind" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "edges" "dst_id");
  let n_defs = 2000 in
  for i = 0 to n_defs - 1 do
    die (Duck_db.insert db "defs"
           [ int_cell i;
             Text ("def_" ^ string_of_int i);
             Text ("h" ^ string_of_int i);
             Text ("s" ^ string_of_int i) ])
  done;
  for i = 1 to n_defs - 1 do
    die (Duck_db.insert db "edges"
           [ int_cell i; int_cell (i - 1); Text "call" ]);
    die (Duck_db.insert db "edges"
           [ int_cell i; int_cell (i / 2); Text "ref" ])
  done;
  die (Duck_db.save db path);
  let bytes = read_file path in
  check "saved file is DUCKDB7 (phase 39)"
    (String.sub bytes 0 8 = "DUCKDB7\n");
  check "defs indexes are packed 'P'"
    (contains bytes (segment_marker 'P' "defs"));
  check "edges index is packed 'P'"
    (contains bytes (segment_marker 'P' "edges"));
  check "no 'U' segment for small-row tables"
    (not (contains bytes (segment_marker 'U' "defs"))
     && not (contains bytes (segment_marker 'U' "edges")));
  let db = die (Duck_db.load path) in
  check "packed def_id lookup"
    (die (Duck_db.lookup_by db "defs" "def_id" (int_cell 1234))
     = [ [ int_cell 1234; Text "def_1234"; Text "h1234";
           Text "s1234" ] ]);
  check "packed def_id lookup at restart boundaries"
    (List.for_all
       (fun i ->
         match die (Duck_db.lookup_by db "defs" "def_id"
                      (int_cell i)) with
         | [ [ Duck_db.Int id; _; _; _ ] ] ->
             id = Int64.of_int i
         | _ -> false)
       [ 0; 15; 16; 17; 511; 512; 1999 ]);
  check "packed hash lookup (text key)"
    (match die (Duck_db.lookup_by db "defs" "hash" (Text "h777")) with
     | [ [ Duck_db.Int 777L; _; _; _ ] ] -> true
     | _ -> false);
  check "packed hash metadata without row fetch"
    (match die (Duck_db.lookup_meta_by db "defs" "hash"
                  (Text "h777")) with
     | [ m ] ->
         m.Duck_db.meta_cells
         = [ Duck_db.Meta_int 777L;
             Duck_db.Meta_text_len 7;
             Duck_db.Meta_text_len 4;
             Duck_db.Meta_text_len 4 ]
     | _ -> false);
  (* dst 500: src 501 (call) and src 1000/1001 (ref, i/2=500) *)
  check "packed edges dst lookup duplicates in order"
    (die (Duck_db.lookup_by db "edges" "dst_id" (int_cell 500))
     = [ [ int_cell 501; int_cell 500; Text "call" ];
         [ int_cell 1000; int_cell 500; Text "ref" ];
         [ int_cell 1001; int_cell 500; Text "ref" ] ]);
  check "packed edges dst metadata src delta"
    (match die (Duck_db.lookup_meta_by db "edges" "dst_id"
                  (int_cell 500)) with
     | [ a; b; c ] ->
         (match (a.Duck_db.meta_cells, b.Duck_db.meta_cells,
                 c.Duck_db.meta_cells) with
          | ( [ Duck_db.Meta_int 501L; _; _ ],
              [ Duck_db.Meta_int 1000L; _; _ ],
              [ Duck_db.Meta_int 1001L; _; _ ] ) -> true
          | _ -> false)
     | _ -> false);
  check "packed batch lookup"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 3; int_cell 1999; int_cell 3;
                    int_cell 5000 ]) with
     | [ [ [ Duck_db.Int 3L; _; _; _ ] ];
         [ [ Duck_db.Int 1999L; _; _; _ ] ];
         [ [ Duck_db.Int 3L; _; _; _ ] ]; [] ] -> true
     | _ -> false);
  check "packed batch metadata"
    (match die (Duck_db.lookup_many_meta_by db "edges" "dst_id"
                  [ int_cell 0; int_cell 1 ]) with
     | [ [ _; _ ]; [ _; _; _ ] ] -> true
     | _ -> false);
  (* overlay on packed snapshot + journal replay *)
  ignore (die (Duck_db.update_by_key db "defs" "def_id" (int_cell 42)
         (fun _ ->
           [ int_cell 42; Text "def_42_new"; Text "h42new";
             Text "s42" ])));
  check "packed overlay update visible"
    (match die (Duck_db.lookup_by db "defs" "def_id" (int_cell 42)) with
     | [ [ _; Text "def_42_new"; _; _ ] ] -> true
     | _ -> false);
  ignore (die (Duck_db.delete_by_key db "defs" "def_id" (int_cell 43)));
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  check "packed journal replay update+delete"
    ((match die (Duck_db.lookup_by db "defs" "def_id"
                   (int_cell 42)) with
      | [ [ _; Text "def_42_new"; _; _ ] ] -> true
      | _ -> false)
     && die (Duck_db.lookup_by db "defs" "def_id" (int_cell 43))
        = []);
  (* sync on packed index: fetch-hash fallback, exact set *)
  let candidates =
    List.init n_defs (fun i ->
        if i = 43 then
          [ int_cell 43; Text "def_43"; Text "h43"; Text "s43" ]
        else if i = 42 then
          [ int_cell 42; Text "def_42_new"; Text "h42new";
            Text "s42" ]
        else if i = 100 then
          [ int_cell 100; Text "def_100_changed"; Text "h100";
            Text "s100" ]
        else
          [ int_cell i;
            Text ("def_" ^ string_of_int i);
            Text ("h" ^ string_of_int i);
            Text ("s" ^ string_of_int i) ])
    @ [ [ int_cell 9000; Text "def_9000"; Text "h9000";
          Text "s9000" ] ]
  in
  let change = die (Duck_db.sync_rows db "defs" "def_id" candidates) in
  check "packed sync change set exact"
    (change.Duck_db.added_keys = [ int_cell 43; int_cell 9000 ]
     && change.Duck_db.modified_keys = [ int_cell 100 ]
     && change.Duck_db.deleted_keys = []
     && change.Duck_db.unchanged_count = n_defs - 2);
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  check "packed sync result persisted"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 100)) with
     | [ [ _; Text "def_100_changed"; _; _ ] ] -> true
     | _ -> false);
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
  check "large-row lookup intact"
    (match die (Duck_db.lookup_by db "sections" "def_id"
                  (int_cell 55)) with
     | [ [ Duck_db.Int 55L; Text body ] ] ->
         String.length body = 3000
     | _ -> false);
  (* ---- entry over u8 length falls back to 'U' ---- *)
  let path3 = Filename.concat dir "longkey.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "k"; "v" ]);
  die (Duck_db.create_index db "t" "k");
  for i = 0 to 49 do
    die (Duck_db.insert db "t"
           [ Text (String.make 300 'k' ^ string_of_int i);
             int_cell i ])
  done;
  die (Duck_db.save db path3);
  let bytes3 = read_file path3 in
  check "oversized entry falls back to 'U'"
    (contains bytes3 (segment_marker 'U' "t")
     && not (contains bytes3 (segment_marker 'P' "t")));
  let db = die (Duck_db.load path3) in
  check "long-key lookup intact"
    (die (Duck_db.lookup_by db "t" "k"
            (Text (String.make 300 'k' ^ "7")))
     = [ [ Text (String.make 300 'k' ^ "7"); int_cell 7 ] ]);
  (* ---- mixed key types + meta delta resets ---- *)
  let path4 = Filename.concat dir "mixed.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "m" [ "k"; "a"; "b" ]);
  die (Duck_db.create_index db "m" "k");
  let rows =
    List.init 64 (fun i ->
        let k =
          if i mod 4 = 0 then Duck_db.Null
          else if i mod 4 = 1 then int_cell (i * 10)
          else if i mod 4 = 2 then int_cell (i * 10 + 1)
          else Text ("t" ^ string_of_int i)
        in
        let a =
          if i mod 3 = 0 then Duck_db.Null else int_cell (i * 100)
        in
        [ k; a; Text "z" ])
  in
  List.iter (fun r -> die (Duck_db.insert db "m" r)) rows;
  die (Duck_db.save db path4);
  let db = die (Duck_db.load path4) in
  check "mixed-key packed Null lookup"
    (List.length (die (Duck_db.lookup_by db "m" "k" Duck_db.Null))
     = 16);
  check "mixed-key packed Int lookup"
    (match die (Duck_db.lookup_by db "m" "k" (int_cell 210)) with
     | [ [ Duck_db.Int 210L; Duck_db.Null; Text "z" ] ] ->
         true
     | _ -> false);
  check "mixed-key packed Text lookup"
    (match die (Duck_db.lookup_by db "m" "k" (Text "t63")) with
     | [ [ Text "t63"; Duck_db.Null; Text "z" ] ] -> true
     | _ -> false);
  check "mixed meta delta reset values"
    (match die (Duck_db.lookup_meta_by db "m" "k" (int_cell 221)) with
     | [ m ] ->
         m.Duck_db.meta_cells
         = [ Duck_db.Meta_int 221L; Duck_db.Meta_int 2200L;
             Duck_db.Meta_text_len 1 ]
     | _ -> false);
  (* ---- row spanning chunk boundary, small average ---- *)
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
  check "chunk-spanning row fetch verified"
    (match die (Duck_db.lookup_by db "s" "id" (int_cell 100)) with
     | [ [ Duck_db.Int 100L; Text body ] ] ->
         String.length body = 3000
     | _ -> false);
  check "rows after spanning row intact"
    (die (Duck_db.lookup_by db "s" "id" (int_cell 199))
     = [ [ int_cell 199; Text "x" ] ]);
  (* ---- empty table index ---- *)
  let path6 = Filename.concat dir "empty.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "e" [ "id"; "v" ]);
  die (Duck_db.create_index db "e" "id");
  die (Duck_db.save db path6);
  let db = die (Duck_db.load path6) in
  check "empty packed index lookup"
    (die (Duck_db.lookup_by db "e" "id" (int_cell 1)) = []);
  (* ---- corruption: row chunk touched vs untouched ---- *)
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
  check "touched row chunk corruption errors"
    (is_error (Duck_db.lookup_by db "defs" "def_id"
                 (int_cell 1234)));
  check "untouched chunk still answers"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 10)) with
     | [ [ Duck_db.Int 10L; _; _; _ ] ] -> true
     | _ -> false);
  (* ---- corruption: packed index block ---- *)
  let cpath2 = Filename.concat dir "corrupt2.duck" in
  write_file cpath2 (read_file path);
  let data2 = read_file cpath2 in
  let marker_pos = find_sub data2 (segment_marker 'P' "edges") in
  check "packed segment located" (marker_pos > 0);
  (* flip inside the first block: header 43B + directory
     MD5 16B + directory; use a late offset in segment *)
  flip_byte cpath2 (marker_pos + 400);
  let db = die (Duck_db.load cpath2) in
  check "packed block corruption errors on probe"
    (is_error (Duck_db.lookup_by db "edges" "dst_id"
                 (int_cell 3))
     || is_error (Duck_db.lookup_by db "edges" "dst_id"
                    (int_cell 1500)));
  check "other index answers despite packed block corruption"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 10)) with
     | [ [ Duck_db.Int 10L; _; _; _ ] ] -> true
     | _ -> false);
  (* ---- DUCKDB5 fixture: load, sync, upgrade ---- *)
  let v5path = Filename.concat dir "v5.duck" in
  write_file v5path (hex_decode v5_hex);
  let db = die (Duck_db.load v5path) in
  check "DUCKDB5 fixture loads with journal row"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 1000)) with
     | [ [ Duck_db.Int 1000L; Text "name3"; Text "tail" ] ] ->
         true
     | _ -> false);
  let candidates =
    List.init 100 (fun i ->
        [ int_cell i;
          Text ("name" ^ string_of_int (i mod 7));
          Text (String.make (i mod 13) 'x') ])
    @ [ [ int_cell 1000; Text "name3"; Text "tail" ] ]
  in
  let change = die (Duck_db.sync_rows db "t" "id" candidates) in
  check "sync on DUCKDB5 sees all rows unchanged"
    (change.Duck_db.unchanged_count = 101
     && change.Duck_db.added_keys = []
     && change.Duck_db.modified_keys = []
     && change.Duck_db.deleted_keys = []);
  die (Duck_db.insert db "t"
         [ int_cell 2000; Text "name1"; Text "new" ]);
  die (Duck_db.save db v5path);
  check "first save upgrades DUCKDB5 to DUCKDB7 (phase 39)"
    (String.sub (read_file v5path) 0 8 = "DUCKDB7\n");
  check "upgrade keeps .bak-fmt5 rollback copy"
    (Sys.file_exists (v5path ^ ".bak-fmt5")
     && String.sub (read_file (v5path ^ ".bak-fmt5")) 0 8
        = "DUCKDB5\n");
  let db = die (Duck_db.load (v5path ^ ".bak-fmt5")) in
  check "rollback copy loads as DUCKDB5"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 1000)) with
     | [ [ Duck_db.Int 1000L; _; _ ] ] -> true
     | _ -> false);
  let db = die (Duck_db.load v5path) in
  check "upgraded file answers packed lookup"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 2000)) with
     | [ [ Duck_db.Int 2000L; Text "name1"; Text "new" ] ] ->
         true
     | _ -> false);
  die (Duck_db.insert db "t"
         [ int_cell 2001; Text "name2"; Text "append" ]);
  die (Duck_db.save db v5path);
  let db = die (Duck_db.load v5path) in
  check "journal append on DUCKDB7 replays (phase 39)"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 2001)) with
     | [ [ Duck_db.Int 2001L; _; _ ] ] -> true
     | _ -> false);
  (* ---- newer magic refused ---- *)
  let v7path = Filename.concat dir "v7.duck" in
  let data = Bytes.of_string (read_file path) in
  Bytes.set data 6 '8';
  write_file v7path (Bytes.unsafe_to_string data);
  check "DUCKDB8 magic refused explicitly (phase 39)"
    (is_error (Duck_db.load v7path));
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
