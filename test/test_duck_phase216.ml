(* Phase 216: geopoly -- polygon blob format and the
   geopoly_* scalar functions with sqlite semantics,
   plus geopoly virtual-table import/export.

   The local sqlite3 3.45.1 has no geopoly module
   (probed: "no such module: geopoly", "no such
   function: geopoly_area"; compile_options carries
   ENABLE_RTREE but not GEOPOLY), so there is no
   differential oracle on this machine.  Expectations
   below are hand-derived from the sqlite geopoly
   documentation and the geopoly.c semantics it
   describes (blob header, signed area, contains_point
   0/1/2, overlap 0..4, within 0/1/2, the lenient
   GeoJSON parser, float32 coordinates, %!g JSON
   rendering at 6 significant digits -- the printf
   shape itself probed against the local sqlite3),
   pinned as synthetic fixtures.  The import fixture
   file is hand-built the way a geopoly-enabled
   sqlite would lay it out (rtree shadows: _node /
   _rowid with a0 = _shape blob / _parent, schema row
   inserted under writable_schema), seeded through
   the system sqlite3 CLI test-side only; product
   code spawns no sqlite3.  Exported files are
   re-imported by our reader and checked with the
   CLI's integrity_check and shadow queries.
   Synthetic data only. *)

open Ocaml_opencode_lib
module G = Duck_geopoly
module S = Sqlite_file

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


let hex s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter
    (fun c ->
      Buffer.add_string buf
        (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

(* ---- polygon fixtures ---- *)

let sq_json = "[[0,0],[2,0],[2,2],[0,2],[0,0]]"
let sq_cw_json = "[[0,0],[0,2],[2,2],[2,0],[0,0]]"
let tri_json = "[[0,0],[4,0],[0,3],[0,0]]"
let inner_json = "[[0.5,0.5],[1,0.5],[1,1],[0.5,1],[0.5,0.5]]"
let partial_json = "[[1,1],[3,1],[3,3],[1,3],[1,1]]"
let far_json = "[[5,5],[6,5],[6,6],[5,6],[5,5]]"
let touch_json = "[[2,0],[4,0],[4,2],[2,2],[2,0]]"
let touch_pt_json = "[[2,2],[4,2],[4,4],[2,4],[2,2]]"

let sq_blob_hex =
  "01000004" ^ "0000000000000000" ^ "0000004000000000"
  ^ "0000004000000040" ^ "0000000000000040"

let blob_of_json j =
  match G.geopoly_blob (G.Text j) with
  | Some b -> b
  | None -> failwith ("bad fixture json " ^ j)

let sq = G.Text sq_json
let tri = G.Text tri_json

let () =
  (* blob format *)
  check "geopoly_blob square bytes pinned"
    (hex (blob_of_json sq_json) = sq_blob_hex);
  check "geopoly_blob triangle header+length"
    (let b = blob_of_json tri_json in
     String.length b = 28
     && hex (String.sub b 0 4) = "01000003");
  check "blob round-trips through geopoly_blob"
    (G.geopoly_blob (G.Blob (blob_of_json sq_json))
     = Some (blob_of_json sq_json));
  check "big-endian blob parses, re-emits little-endian"
    (let be =
       let buf = Buffer.create 36 in
       Buffer.add_string buf "\000\000\000\004";
       List.iter
         (fun (x, y) ->
           List.iter
             (fun f ->
               let bits = Int32.bits_of_float f in
               for k = 3 downto 0 do
                 Buffer.add_char buf
                   (Char.chr
                      (Int32.to_int
                         (Int32.logand
                            (Int32.shift_right_logical bits
                               (8 * k))
                            0xffl)))
               done)
             [ x; y ])
         [ (0., 0.); (2., 0.); (2., 2.); (0., 2.) ];
       Buffer.contents buf
     in
     G.geopoly_blob (G.Blob be) = Some (blob_of_json sq_json)
     && G.geopoly_area (G.Blob be) = Some 4.0);
  check "blob with flag 2 is not a polygon"
    (G.geopoly_area
       (G.Blob ("\002\000\000\003" ^ String.make 24 '\000'))
     = None);
  check "blob with wrong length is not a polygon"
    (G.geopoly_area
       (G.Blob ("\001\000\000\004" ^ String.make 24 '\000'))
     = None);
  check "blob with 2 vertices is not a polygon"
    (G.geopoly_area
       (G.Blob ("\001\000\000\002" ^ String.make 16 '\000'))
     = None);
  check "text holding blob bytes is not a polygon"
    (G.geopoly_area (G.Text (blob_of_json sq_json)) = None);
  check "blob holding JSON text is not a polygon"
    (G.geopoly_area (G.Blob sq_json) = None);
  check "null/int/float are not polygons"
    (G.geopoly_area G.Null = None
     && G.geopoly_area (G.Int 3L) = None
     && G.geopoly_area (G.Float 1.5) = None);

  (* GeoJSON parser leniency and strictness *)
  check "extra coordinates per vertex are discarded"
    (G.geopoly_area
       (G.Text
          "[[0,0,9],[2,0,9],[2,2,9],[0,2,9],[0,0,9]]")
     = Some 4.0);
  check "trailing comma and whitespace accepted"
    (G.geopoly_area
       (G.Text "  [ [0,0] , [2,0] , [2,2] , [0,2] , [0,0] , ] ")
     = Some 4.0);
  check "exponent coordinates accepted"
    (G.geopoly_area
       (G.Text "[[0,0],[2e0,0],[2,2.0],[0,2],[0,0]]")
     = Some 4.0);
  check "unclosed ring rejected"
    (G.geopoly_area (G.Text "[[0,0],[2,0],[2,2],[0,2]]")
     = None);
  check "three-vertex ring rejected"
    (G.geopoly_area (G.Text "[[0,0],[2,0],[0,0]]") = None);
  check "leading-zero number rejected"
    (G.geopoly_area
       (G.Text "[[0,0],[02,0],[2,2],[0,2],[0,0]]")
     = None);
  check "plus-signed number rejected"
    (G.geopoly_area
       (G.Text "[[0,0],[+2,0],[2,2],[0,2],[0,0]]")
     = None);
  check "bare fraction rejected"
    (G.geopoly_area
       (G.Text "[[0,0],[2,0],[2,2],[0,.5],[0,0]]")
     = None);
  check "trailing-dot number rejected"
    (G.geopoly_area
       (G.Text "[[0,0],[2.,0],[2,2],[0,2],[0,0]]")
     = None);
  check "trailing garbage rejected"
    (G.geopoly_area (G.Text (sq_json ^ "x")) = None);
  check "coordinates are float32-rounded"
    (G.geopoly_area
       (G.Text "[[0,0],[16777217,0],[0,1],[0,0]]")
     = Some 8388608.0);

  (* area *)
  check "area square/triangle"
    (G.geopoly_area sq = Some 4.0
     && G.geopoly_area tri = Some 6.0);
  check "area is signed: clockwise is negative"
    (G.geopoly_area (G.Text sq_cw_json) = Some (-4.0));
  check "area concave L"
    (G.geopoly_area
       (G.Text "[[0,0],[3,0],[3,1],[1,1],[1,3],[0,3],[0,0]]")
     = Some 5.0);
  check "area bowtie cancels to zero"
    (G.geopoly_area
       (G.Text "[[0,0],[2,2],[2,0],[0,2],[0,0]]")
     = Some 0.0);
  check "area invalid is NULL"
    (G.geopoly_area (G.Text "hello") = None);

  (* json / svg rendering *)
  check "geopoly_json square"
    (G.geopoly_json sq
     = Some "[[0.0,0.0],[2.0,0.0],[2.0,2.0],[0.0,2.0],[0.0,0.0]]");
  check "geopoly_json 6 significant digits"
    (G.geopoly_json
       (G.Text "[[0.1,0],[1234567,0],[1234567,1],[0.1,1],[0.1,0]]")
     = Some
         "[[0.1,0.0],[1.23457e+06,0.0],[1.23457e+06,1.0],[0.1,1.0],[0.1,0.0]]");
  check "geopoly_json of blob input"
    (G.geopoly_json (G.Blob (blob_of_json tri_json))
     = Some "[[0.0,0.0],[4.0,0.0],[0.0,3.0],[0.0,0.0]]");
  check "geopoly_svg plain and with attributes"
    (G.geopoly_svg sq []
     = Some "<polyline points='0,0 2,0 2,2 0,2 0,0'></polyline>"
     && G.geopoly_svg sq [ Some "class=\"poly\""; None; Some "" ]
        = Some
            "<polyline points='0,0 2,0 2,2 0,2 0,0' class=\"poly\"></polyline>");
  check "geopoly_svg invalid is NULL"
    (G.geopoly_svg (G.Text "x") [] = None);

  (* bbox / group_bbox *)
  check "geopoly_bbox triangle"
    (G.geopoly_json
       (G.Blob
          (match G.geopoly_bbox tri with
           | Some b -> b
           | None -> ""))
     = Some "[[0.0,0.0],[4.0,0.0],[4.0,3.0],[0.0,3.0],[0.0,0.0]]");
  check "geopoly_group_bbox unions valid polygons"
    (match
       G.geopoly_group_bbox
         [ sq; G.Text far_json; G.Text "junk"; G.Null ]
     with
     | Some b ->
         G.geopoly_json (G.Blob b)
         = Some "[[0.0,0.0],[6.0,0.0],[6.0,6.0],[0.0,6.0],[0.0,0.0]]"
     | None -> false);
  check "geopoly_group_bbox invalid blob contributes zeros"
    (match
       G.geopoly_group_bbox
         [ G.Blob ("\002\000\000\003" ^ String.make 24 '\000') ]
     with
     | Some b ->
         G.geopoly_json (G.Blob b)
         = Some "[[0.0,0.0],[0.0,0.0],[0.0,0.0],[0.0,0.0],[0.0,0.0]]"
     | None -> false);
  check "geopoly_group_bbox empty/invalid-text is NULL"
    (G.geopoly_group_bbox [] = None
     && G.geopoly_group_bbox [ G.Text "junk"; G.Null ] = None);

  (* contains_point: 2 inside, 1 boundary, 0 outside *)
  let cp p x y = G.geopoly_contains_point p x y in
  check "contains_point inside/boundary/vertex/outside"
    (cp sq (G.Float 1.) (G.Float 1.) = Some 2
     && cp sq (G.Float 0.) (G.Float 1.) = Some 1
     && cp sq (G.Float 2.) (G.Float 2.) = Some 1
     && cp sq (G.Float 1.) (G.Float 0.) = Some 1
     && cp sq (G.Float 3.) (G.Float 1.) = Some 0
     && cp sq (G.Float (-1.)) (G.Float (-1.)) = Some 0);
  check "contains_point triangle hypotenuse"
    (cp tri (G.Float 1.) (G.Float 1.) = Some 2
     && cp tri (G.Float 2.) (G.Float 1.5) = Some 1
     && cp tri (G.Float 3.) (G.Float 2.) = Some 0);
  check "contains_point concave notch"
    (let l =
       G.Text "[[0,0],[3,0],[3,1],[1,1],[1,3],[0,3],[0,0]]"
     in
     cp l (G.Float 2.) (G.Float 2.) = Some 0
     && cp l (G.Float 0.5) (G.Float 2.) = Some 2
     && cp l (G.Float 1.) (G.Float 2.) = Some 1);
  check "contains_point bowtie lobe"
    (cp
       (G.Text "[[0,0],[2,2],[2,0],[0,2],[0,0]]")
       (G.Float 0.5) (G.Float 1.)
     = Some 2);
  check "contains_point coercion: text and null coords"
    (cp sq (G.Text "1") (G.Text "1") = Some 2
     && cp sq G.Null G.Null = Some 1
     && cp sq (G.Text "junk") (G.Float 1.) = Some 1);
  check "contains_point invalid polygon is NULL"
    (cp (G.Text "x") (G.Float 0.) (G.Float 0.) = None);

  (* overlap 0..4 / within 0..2 *)
  let ov a b = G.geopoly_overlap (G.Text a) (G.Text b) in
  let wi a b = G.geopoly_within (G.Text a) (G.Text b) in
  check "overlap disjoint/touching edge/touching point"
    (ov sq_json far_json = Some 0
     && ov sq_json touch_json = Some 0
     && ov sq_json touch_pt_json = Some 0);
  check "overlap partial both ways"
    (ov sq_json partial_json = Some 1
     && ov partial_json sq_json = Some 1);
  check "overlap containment codes 2 and 3"
    (ov inner_json sq_json = Some 2
     && ov sq_json inner_json = Some 3);
  check "overlap identical is 4"
    (ov sq_json sq_json = Some 4);
  check "overlap inner touching boundary still 2"
    (ov "[[0,0.5],[1,0.5],[1,1],[0,1],[0,0.5]]" sq_json
     = Some 2);
  check "overlap ignores winding"
    (ov sq_cw_json inner_json = Some 3
     && wi inner_json sq_cw_json = Some 1);
  check "within contained/same/outside/partial"
    (wi inner_json sq_json = Some 1
     && wi sq_json sq_json = Some 2
     && wi sq_json inner_json = Some 0
     && wi sq_json partial_json = Some 0
     && wi far_json sq_json = Some 0);
  check "overlap/within invalid is NULL"
    (ov sq_json "junk" = None && wi "junk" sq_json = None);

  (* ccw / xform / regular *)
  check "geopoly_ccw reverses clockwise, keeps ccw"
    (G.geopoly_ccw (G.Text sq_cw_json)
     = Some (blob_of_json sq_json)
     && G.geopoly_ccw sq = Some (blob_of_json sq_json));
  check "geopoly_xform translate"
    (match
       G.geopoly_xform sq
         [ G.Int 1L; G.Int 0L; G.Int 0L; G.Int 1L;
           G.Float 10.; G.Float (-1.) ]
     with
     | Some b ->
         G.geopoly_json (G.Blob b)
         = Some
             "[[10.0,-1.0],[12.0,-1.0],[12.0,1.0],[10.0,1.0],[10.0,-1.0]]"
     | None -> false);
  check "geopoly_xform flip negates area"
    (match
       G.geopoly_xform sq
         [ G.Int (-1L); G.Int 0L; G.Int 0L; G.Int 1L;
           G.Int 0L; G.Int 0L ]
     with
     | Some b -> G.geopoly_area (G.Blob b) = Some (-4.0)
     | None -> false);
  check "geopoly_regular square approx"
    (match
       G.geopoly_regular (G.Float 0.) (G.Float 0.)
         (G.Float 1.) (G.Int 4L)
     with
     | Some b ->
         (match G.geopoly_area (G.Blob b) with
          | Some a -> Float.abs (a -. 2.0) < 1e-3
          | None -> false)
         && String.length b = 36
     | None -> false);
  check "geopoly_regular rejects n<3 and r<=0, caps n"
    (G.geopoly_regular (G.Float 0.) (G.Float 0.)
       (G.Float 1.) (G.Int 2L)
     = None
     && G.geopoly_regular (G.Float 0.) (G.Float 0.)
          (G.Float 0.) (G.Int 5L)
        = None
     && G.geopoly_regular (G.Float 0.) (G.Float 0.)
          (G.Float (-1.)) (G.Int 5L)
        = None
     && (match
           G.geopoly_regular (G.Float 0.) (G.Float 0.)
             (G.Float 1.) (G.Int 2000L)
         with
         | Some b -> String.length b = 4 + 8000
         | None -> false));
  check "geopoly_debug is NULL-valued no-op"
    (G.geopoly_debug (G.Int 1L) = ());
  check "overlap collinear shared partial edge is disjoint"
    (ov sq_json "[[2,0.5],[4,0.5],[4,1.5],[2,1.5],[2,0.5]]"
     = Some 0);
  check "overlap identical but rotated start is 4"
    (ov sq_json "[[2,2],[0,2],[0,0],[2,0],[2,2]]" = Some 4);
  check "area of NaN-coordinate blob is NULL"
    (let nan_blob =
       "\001\000\000\003"
       ^ "\000\000\192\127" ^ String.make 20 '\000'
     in
     G.geopoly_area (G.Blob nan_blob) = None);
  check "group_bbox zeros from invalid blob widen union"
    (match
       G.geopoly_group_bbox
         [ G.Text far_json;
           G.Blob ("\002\000\000\003" ^ String.make 24 '\000') ]
     with
     | Some b ->
         G.geopoly_json (G.Blob b)
         = Some "[[0.0,0.0],[6.0,0.0],[6.0,6.0],[0.0,6.0],[0.0,0.0]]"
     | None -> false);
  check "geopoly_regular triangle area approx"
    (match
       G.geopoly_regular (G.Float 0.) (G.Float 0.)
         (G.Float 1.) (G.Int 3L)
     with
     | Some b ->
         (match G.geopoly_area (G.Blob b) with
          | Some a -> Float.abs (a -. 1.299038) < 1e-3
          | None -> false)
     | None -> false);
  check "contains_point reflex vertex is boundary"
    (cp
       (G.Text "[[0,0],[3,0],[3,1],[1,1],[1,3],[0,3],[0,0]]")
       (G.Float 1.) (G.Float 1.)
     = Some 1)

(* ---- import / export fixture ---- *)

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let sqlite_cli path sql =
  let oc =
    Unix.open_process_out
      ("sqlite3 -batch -bail " ^ Filename.quote path)
  in
  output_string oc sql;
  output_string oc "\n";
  match Unix.close_process_out oc with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith ("fixture sqlite3 failed: " ^ sql)

let sqlite_query path sql =
  let ic =
    Unix.open_process_in
      ("sqlite3 -batch -noheader -list "
       ^ Filename.quote path ^ " " ^ Filename.quote sql)
  in
  let buf = Buffer.create 256 in
  (try
     while true do
       Buffer.add_channel buf ic 4096
     done
   with End_of_file -> ());
  match Unix.close_process_in ic with
  | Unix.WEXITED 0 -> Buffer.contents buf
  | _ -> failwith ("sqlite3 query failed: " ^ sql)

(* node blob for a leaf: depth 0, cells (id, mnx, mxx,
   mny, mxy), zero-padded to the dims=2 node size
   min(4+51*24, 4096-64) = 1228 *)
let node_blob_hex cells =
  let buf = Buffer.create 1228 in
  let put16 v =
    Buffer.add_char buf (Char.chr ((v lsr 8) land 0xff));
    Buffer.add_char buf (Char.chr (v land 0xff))
  in
  put16 0;
  put16 (List.length cells);
  List.iter
    (fun (id, mnx, mxx, mny, mxy) ->
      for k = 7 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right_logical id (8 * k))
                   0xffL)))
      done;
      List.iter
        (fun f ->
          let bits = Int32.bits_of_float f in
          for k = 3 downto 0 do
            Buffer.add_char buf
              (Char.chr
                 (Int32.to_int
                    (Int32.logand
                       (Int32.shift_right_logical bits (8 * k))
                       0xffl)))
          done)
        [ mnx; mxx; mny; mxy ])
    cells;
  let s = Buffer.contents buf in
  hex (s ^ String.make (1228 - String.length s) '\000')

let seed_geopoly_table path name decl_sql aux_cols rows =
  (* rows: (rowid, bbox option, shape sql literal, aux
     sql literals) *)
  let aux_defs =
    String.concat ""
      (List.mapi
         (fun i _ -> ",a" ^ string_of_int (i + 1))
         aux_cols)
  in
  sqlite_cli path
    (Printf.sprintf
       "CREATE TABLE %s_node(nodeno INTEGER PRIMARY KEY,data);\n\
        CREATE TABLE %s_rowid(rowid INTEGER PRIMARY KEY,nodeno,a0%s);\n\
        CREATE TABLE %s_parent(nodeno INTEGER PRIMARY KEY,parentnode);"
       name name aux_defs name);
  let cells =
    List.map
      (fun (id, bbox, _, _) ->
        let mnx, mxx, mny, mxy =
          Option.value bbox ~default:(0., 0., 0., 0.)
        in
        (id, mnx, mxx, mny, mxy))
      rows
  in
  sqlite_cli path
    (Printf.sprintf "INSERT INTO %s_node VALUES(1,x'%s');"
       name (node_blob_hex cells));
  List.iter
    (fun (id, _, shape_sql, aux_sql) ->
      sqlite_cli path
        (Printf.sprintf "INSERT INTO %s_rowid VALUES(%Ld,1,%s%s);"
           name id shape_sql
           (String.concat ""
              (List.map (fun a -> "," ^ a) aux_sql))))
    rows;
  (* the schema row goes in through python3 sqlite3:
     the CLI refuses sqlite_master writes even under
     writable_schema on this build, the library
     accepts them (probed) *)
  let oc =
    Unix.open_process_out "python3 -"
  in
  output_string oc
    (Printf.sprintf
       "import sqlite3\n\
        c = sqlite3.connect(%S)\n\
        c.execute('PRAGMA writable_schema=ON')\n\
        c.execute(\"INSERT INTO sqlite_master(type,name,tbl_name,rootpage,sql) VALUES('table',?,?,0,?)\", (%S, %S, %S))\n\
        c.commit()\n"
       path name name decl_sql);
  match Unix.close_process_out oc with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith "fixture python3 schema insert failed"

let () =
  let dir = temp_dir "duck216" in
  let fixture = Filename.concat dir "fixture.db" in
  sqlite_cli fixture
    "CREATE TABLE plain(id INTEGER PRIMARY KEY, name);\n\
     INSERT INTO plain VALUES(1,'one');";
  let sq_hex = sq_blob_hex in
  let tri_hex = hex (blob_of_json tri_json) in
  let bad_blob_hex =
    hex ("\002\000\000\003" ^ String.make 24 '\000')
  in
  seed_geopoly_table fixture "geo"
    "CREATE VIRTUAL TABLE geo USING geopoly(label, weight)"
    [ "label"; "weight" ]
    [ (1L, Some (0., 2., 0., 2.),
       Printf.sprintf "x'%s'" sq_hex, [ "'sq'"; "1.5" ]);
      (5L, Some (0., 4., 0., 3.),
       Printf.sprintf "x'%s'" tri_hex, [ "'tri'"; "7" ]);
      (9L, None, Printf.sprintf "x'%s'" bad_blob_hex,
       [ "'badblob'"; "NULL" ]) ];
  seed_geopoly_table fixture "geo_noaux"
    "CREATE VIRTUAL TABLE geo_noaux USING geopoly" []
    [ (3L, Some (0., 2., 0., 2.),
       Printf.sprintf "x'%s'" sq_hex, []) ];
  seed_geopoly_table fixture "geo_empty"
    "CREATE VIRTUAL TABLE geo_empty USING geopoly()" [] [];
  (* demote: leaf bbox disagrees with the shape bbox *)
  seed_geopoly_table fixture "geo_bad"
    "CREATE VIRTUAL TABLE geo_bad USING geopoly(label)"
    [ "label" ]
    [ (1L, Some (0., 9., 0., 9.),
       Printf.sprintf "x'%s'" sq_hex, [ "'x'" ]) ];
  (* demote: NULL _shape (sqlite insert refuses it) *)
  seed_geopoly_table fixture "geo_null"
    "CREATE VIRTUAL TABLE geo_null USING geopoly(label)"
    [ "label" ]
    [ (1L, None, "NULL", [ "'x'" ]) ];

  let db, report = die (S.import_to_duck fixture) in
  check "import: geopoly tables rebuilt, plain kept"
    (List.mem ("geo", 3) report.S.ir_imported
     && List.mem ("geo_noaux", 1) report.S.ir_imported
     && List.mem ("geo_empty", 0) report.S.ir_imported
     && List.mem ("plain", 1) report.S.ir_imported);
  check "import: shadows consumed"
    (List.for_all
       (fun n -> List.mem n report.S.ir_shadow_tables)
       [ "geo_node"; "geo_rowid"; "geo_parent";
         "geo_noaux_node"; "geo_empty_rowid" ]);
  check "import: bbox-mismatch and null-shape demote named"
    (List.exists
       (fun (n, r) -> n = "geo_bad" && contains r "geopoly")
       report.S.ir_skipped
     && List.exists
          (fun (n, r) -> n = "geo_null" && contains r "geopoly")
          report.S.ir_skipped
     && List.mem ("geo_bad_rowid", 1) report.S.ir_imported
     && List.mem ("geo_null_rowid", 1) report.S.ir_imported);
  check "import: logical rows in rowid order, aux kept"
    (die (Duck_db.select_all db "geo")
     = [ [ Duck_db.Text (blob_of_json sq_json);
           Text "sq"; Text "1.5" ];
         [ Text (blob_of_json tri_json); Text "tri"; Int 7L ];
         [ Text ("\002\000\000\003" ^ String.make 24 '\000');
           Text "badblob"; Null ] ]);
  check "import: columns are _shape + aux"
    (Duck_db.table_columns db "geo"
     = Some [ "_shape"; "label"; "weight" ]
     && Duck_db.table_columns db "geo_noaux"
        = Some [ "_shape" ]);
  check "import: aux float counted"
    (report.S.ir_float_cells >= 1);

  (* derivation + export round trip *)
  let options, sor = die (S.write_options_of_sqlite_file fixture) in
  check "derive: geopoly specs derived"
    (sor.S.sor_geopoly_tables = 3
     && List.map fst options.S.wo_geopoly
        = [ "geo"; "geo_noaux"; "geo_empty" ]
     && (List.assoc "geo" options.S.wo_geopoly).S.gp_aux_columns
        = [ "label"; "weight" ]);
  let exported = Filename.concat dir "exported.db" in
  let wr =
    die
      (S.write_sqlite_file_with_options db options exported)
  in
  check "export: geopoly tables written with shadows"
    (wr.S.wr_geopoly_tables = 3);
  check "export: integrity_check ok"
    (sqlite_query exported "PRAGMA integrity_check;" = "ok\n");
  check "export: schema carries geopoly declaration"
    (contains
       (sqlite_query exported
          "SELECT sql FROM sqlite_master WHERE name='geo';")
       "USING geopoly");
  check "export: shadow a0 holds the shape blob"
    (contains
       (sqlite_query exported
          "SELECT hex(a0) || '|' || a1 FROM geo_rowid ORDER BY rowid;")
       (String.uppercase_ascii sq_hex ^ "|sq"));
  let db2, report2 = die (S.import_to_duck exported) in
  check "round trip: logical rows identical"
    (report2.S.ir_skipped
     |> List.for_all (fun (n, _) -> n = "geo_bad" || n = "geo_null")
     && die (Duck_db.select_all db2 "geo")
        = die (Duck_db.select_all db "geo")
     && die (Duck_db.select_all db2 "geo_noaux")
        = die (Duck_db.select_all db "geo_noaux"));

  (* manual export: JSON text shape, blob shape,
     invalid blob bytes, many rows (multi-node tree) *)
  let manual rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "shapes" [ "_shape"; "label" ]);
    die (Duck_db.import_rows d "shapes" rows);
    d
  in
  let spec = { S.gp_aux_columns = [ "label" ] } in
  let manual_path = Filename.concat dir "manual.db" in
  let many =
    List.init 200 (fun i ->
        let x = float_of_int (i mod 50) in
        [ Duck_db.Text
            (Printf.sprintf
               "[[%g,0],[%g,0],[%g,1],[%g,1],[%g,0]]" x
               (x +. 1.) (x +. 1.) x x);
          Text ("s" ^ string_of_int i) ])
  in
  let manual_wr =
    die
      (S.write_sqlite_file_with_options
         (manual
            ([ [ Duck_db.Text sq_json; Text "json" ];
               [ Text (blob_of_json tri_json); Text "blob" ];
               [ Text ("\002\000\000\003"
                       ^ String.make 24 '\000');
                 Text "badblob" ] ]
             @ many))
         { S.no_write_options with
           wo_geopoly = [ ("shapes", spec) ] }
         manual_path)
  in
  check "manual export: 203 rows, one geopoly table"
    (manual_wr.S.wr_rows = 203
     && manual_wr.S.wr_geopoly_tables = 1
     && manual_wr.S.wr_tables = 4);
  check "manual export: integrity_check ok"
    (sqlite_query manual_path "PRAGMA integrity_check;"
     = "ok\n");
  let mdb, mreport = die (S.import_to_duck manual_path) in
  check "manual round trip: JSON shape stored as blob"
    (mreport.S.ir_skipped = []
     && (match die (Duck_db.select_all mdb "shapes") with
         | [ Duck_db.Text shape; Text "json" ] :: _ ->
             shape = blob_of_json sq_json
         | _ -> false)
     && List.length (die (Duck_db.select_all mdb "shapes"))
        = 203);

  (* refusals *)
  let refusal name options duck =
    match
      S.write_sqlite_file_with_options duck options
        (Filename.concat dir (name ^ ".db"))
    with
    | Error msg -> msg
    | Ok _ -> ""
  in
  check "export refuses invalid JSON shape named"
    (contains
       (refusal "badjson"
          { S.no_write_options with
            wo_geopoly = [ ("shapes", spec) ] }
          (manual [ [ Duck_db.Text "[bad"; Text "x" ] ]))
       "_shape does not contain a valid polygon");
  check "export refuses NULL shape named"
    (contains
       (refusal "nullshape"
          { S.no_write_options with
            wo_geopoly = [ ("shapes", spec) ] }
          (manual [ [ Duck_db.Null; Text "x" ] ]))
       "_shape does not contain a valid polygon");
  check "export refuses columns mismatch"
    (contains
       (refusal "cols"
          { S.no_write_options with
            wo_geopoly =
              [ ("shapes", { S.gp_aux_columns = [ "other" ] }) ] }
          (manual []))
       "do not match");
  check "export refuses _shape as aux column"
    (contains
       (refusal "shapeaux"
          { S.no_write_options with
            wo_geopoly =
              [ ("shapes", { S.gp_aux_columns = [ "_shape" ] }) ] }
          (manual []))
       "duplicate");
  check "export refuses geopoly+rtree on one table"
    (contains
       (refusal "both"
          { S.no_write_options with
            wo_geopoly = [ ("shapes", spec) ];
            wo_rtree =
              [ ( "shapes",
                  { S.rt_i32 = false; rt_id_column = "_shape";
                    rt_coord_columns = [ "label"; "x" ];
                    rt_aux_columns = [] } ) ] }
          (manual []))
       "both");
  Printf.printf "FIXTURE %s\n%!" dir;
  if !failures > 0 then begin
    Printf.printf "%d/%d FAILED\n%!" !failures !total;
    exit 1
  end
  else Printf.printf "all %d ok\n%!" !total
