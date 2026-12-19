(* Buffer growth + Printf format matrix.
   Exercises Buffer create/add_string/add_char/add_substring/contents/
   length/reset, Printf %d %05d %-8s %x %X %o %c %% %s with widths,
   String.make / String.concat / Bytes mutation. *)
let () =
  let buf = Buffer.create 16 in
  for i = 1 to 12 do
    Buffer.add_string buf (Printf.sprintf "%02d:%s;" i (String.make i '*'))
  done;
  Printf.printf "len=%d\n%s\n" (Buffer.length buf) (Buffer.contents buf);
  Buffer.reset buf;
  Buffer.add_char buf '[';
  Buffer.add_substring buf "hello world" 6 5;
  Buffer.add_char buf ']';
  Printf.printf "%s len=%d\n" (Buffer.contents buf) (Buffer.length buf);
  Printf.printf "|%5d|%-5d|%05d|%+d|% d|\n" 42 42 42 42 42;
  Printf.printf "|%8s|%-8s|%.3s|\n" "abc" "abc" "abcdef";
  Printf.printf "%x %X %o %c %%\n" 255 255 64 'Z';
  let b = Bytes.of_string "mutable" in
  Bytes.set b 0 'M';
  Bytes.blit_string "table" 0 b 2 5;
  Printf.printf "%s\n" (Bytes.to_string b);
  Printf.printf "%s\n" (String.concat "-" [ "a"; "bb"; "ccc" ])
