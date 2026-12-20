(* Differential oracle for the openapi_snapshot crate. Drives the
   real lib/openapi_snapshot.ml (pure data: raw_length +
   gzip_base64 = String.concat "" of 714 chunks). No dependencies,
   no stubs. Mirrored line for line by openapi_snapshot_harness.sla:
   scalar facts, char-class census, a mod-2^31 djb2 checksum (fits
   OCaml 63-bit int and SLA i64 alike), every 100-char slice of the
   base64 (the original chunk boundaries; last slice 40 chars) for
   whole-string byte equality, and boundary slices. *)

let () =
  let b64 = Openapi_snapshot.gzip_base64 in
  let n = String.length b64 in
  Printf.printf "raw_length=%d\n" Openapi_snapshot.raw_length;
  Printf.printf "b64_length=%d\n" n;
  Printf.printf "b64_len_mod4=%d\n" (n mod 4);
  Printf.printf "raw_len_mod3=%d\n" (Openapi_snapshot.raw_length mod 3);
  Printf.printf "first16=%s\n" (String.sub b64 0 16);
  Printf.printf "last16=%s\n" (String.sub b64 (n - 16) 16);
  let upper = ref 0 and lower = ref 0 and digit = ref 0 in
  let plus = ref 0 and slash = ref 0 and pad = ref 0 and other = ref 0 in
  let hash = ref 5381 in
  String.iter
    (fun c ->
      let code = Char.code c in
      if code >= 65 && code <= 90 then incr upper
      else if code >= 97 && code <= 122 then incr lower
      else if code >= 48 && code <= 57 then incr digit
      else if code = 43 then incr plus
      else if code = 47 then incr slash
      else if code = 61 then incr pad
      else incr other;
      hash := ((!hash * 33) + code) mod 2147483647)
    b64;
  Printf.printf "upper=%d lower=%d digit=%d plus=%d slash=%d pad=%d other=%d\n"
    !upper !lower !digit !plus !slash !pad !other;
  Printf.printf "djb2_mod=%d\n" !hash;
  let i = ref 0 in
  let idx = ref 0 in
  while !i < n do
    let len = min 100 (n - !i) in
    Printf.printf "chunk[%d]=%s\n" !idx (String.sub b64 !i len);
    i := !i + 100;
    incr idx
  done;
  Printf.printf "chunks=%d\n" !idx;
  Printf.printf "sub_first1=%s\n" (String.sub b64 0 1);
  Printf.printf "sub_last1=%s\n" (String.sub b64 (n - 1) 1);
  Printf.printf "sub_cross99=%s\n" (String.sub b64 99 2);
  Printf.printf "sub_tail40=%s\n" (String.sub b64 (n - 40) 40);
  Printf.printf "sub_empty_len=%d\n" (String.length (String.sub b64 n 0));
  Printf.printf "repeat_equal=%b\n" (b64 = Openapi_snapshot.gzip_base64);
  Printf.printf "raw_positive=%b\n" (Openapi_snapshot.raw_length > 0);
  Printf.printf "gzip_magic_b64=%b\n" (String.sub b64 0 4 = "H4sI")
