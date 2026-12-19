(* Standalone test for Duck_db bounded engine + kv semantics.
   Build: ocamlopt -I lib lib/duck_db.ml test/test_duck_db.ml -o /tmp/test_duck_db *)

let failures = ref 0

let check name cond =
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let () =
  let db = Duck_db.open_db () in
  check "kv_init" (Duck_db.kv_init db = Ok ());
  check "kv_init idempotent" (Duck_db.kv_init db = Ok ());
  check "get miss" (Duck_db.kv_get db "a" = None);
  check "set a"
    (Duck_db.kv_set db ~now_ms:1000L "a" "{\"x\":1}" = Ok ());
  check "get a" (Duck_db.kv_get db "a" = Some "{\"x\":1}");
  check "set replace"
    (Duck_db.kv_set db ~now_ms:2000L "a" "{\"x\":2}" = Ok ());
  check "get replaced" (Duck_db.kv_get db "a" = Some "{\"x\":2}");
  ignore (Duck_db.kv_set db ~now_ms:2000L "ab" "1");
  ignore (Duck_db.kv_set db ~now_ms:2000L "b" "2");
  check "prefix scan order"
    (Duck_db.kv_scan_prefix db "a" = [ ("a", "{\"x\":2}"); ("ab", "1") ]);
  check "delete" (Duck_db.kv_delete db "ab" = Ok 1);
  check "delete gone" (Duck_db.kv_get db "ab" = None);
  (* bounds: honest errors, no truncation *)
  let long_value = String.make 32 'x' in
  check "cell over 31B rejected"
    (match Duck_db.kv_set db ~now_ms:1L "big" long_value with
     | Error _ -> true
     | Ok () -> false);
  check "cell at 31B accepted"
    (Duck_db.kv_set db ~now_ms:1L "big" (String.make 31 'x') = Ok ());
  check "9 columns rejected"
    (match
       Duck_db.create_table db "wide"
         [ "a"; "b"; "c"; "d"; "e"; "f"; "g"; "h"; "i" ]
     with
     | Error _ -> true
     | Ok () -> false);
  ignore (Duck_db.create_table db "t2" [ "a" ]);
  ignore (Duck_db.create_table db "t3" [ "a" ]);
  ignore (Duck_db.create_table db "t4" [ "a" ]);
  check "5th table rejected"
    (match Duck_db.create_table db "t5" [ "a" ] with
     | Error _ -> true
     | Ok () -> false);
  let db2 = Duck_db.open_db () in
  ignore (Duck_db.kv_init db2);
  let rec fill i =
    if i < 32 then begin
      ignore
        (Duck_db.kv_set db2 ~now_ms:1L (Printf.sprintf "k%02d" i) "v");
      fill (i + 1)
    end
  in
  fill 0;
  check "33rd row rejected"
    (match Duck_db.kv_set db2 ~now_ms:1L "k32" "v" with
     | Error _ -> true
     | Ok () -> false);
  if !failures > 0 then exit 1 else Printf.printf "all ok\n"
