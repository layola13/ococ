let bits f = Printf.sprintf "%016Lx" (Int64.bits_of_float f)
let show label = function
  | None -> Printf.printf "%s none\n" label
  | Some f -> Printf.printf "%s %s %.17g\n" label (bits f) f
let ss label s t = show label (Fuzzy.single_score s t)
let () =
  ss "exact" "session" "session";
  ss "prefix" "ses" "session list";
  ss "scattered" "ses" "switches";
  ss "camel" "fb" "fooBar";
  ss "midword" "fb" "fooxbar";
  ss "empty-search" "" "x";
  ss "empty-target" "a" "";
  ss "space-search" " " " ";
  ss "feff-space" "\u{feff} " "\u{feff}";
  ss "trim-search" "  ses  " "session";
  ss "nbsp-trim" "\u{a0}ses\u{3000}" "session";
  ss "spaces" "ses new" "new session";
  ss "spaces-rev" "new ses" "new session";
  ss "spaces-dup" "ses ses" "session";
  ss "spaces-partial" "ses zzz" "session";
  ss "spaces-whole" "new session" "new session";
  ss "case-upper" "FB" "foobar";
  ss "case-target" "fb" "FOOBAR";
  ss "dotted-I-search" "\u{130}" "i";
  ss "dotted-I-target" "i" "\u{130}stanbul";
  ss "kelvin" "k" "\u{212a}";
  ss "angstrom-sign" "a" "\u{212b}";
  ss "accent" "cafe" "Café crème";
  ss "accent-search" "crème" "cream creme";
  ss "combining" "cafe" "Cafe\u{301}";
  ss "oslash" "o" "Ø";
  ss "greek-accent" "α" "ά";
  ss "greek-case" "ΑΒ" "αβγ";
  ss "cyrillic" "ПР" "привет";
  ss "fullwidth" "ＡＢ" "ａｂｃ";
  ss "emoji" "🧭" "a🧭b";
  ss "emoji-search-mid" "a🧭" "xa🧭b";
  ss "invalid-ff-fe" "\xff" "\xfe";
  ss "invalid-search" "\xffa" "\xffa";
  ss "overlong" "\xc0\x80" "\xff\xff";
  ss "surrogate-utf8" "\xed\xa0\x80" "\xff\xff\xff";
  ss "truncated" "\xe2\x82" "\xff\xff";
  ss "digit" "a1" "a1";
  ss "digit-scatter" "a1" "ax1";
  ss "punct" "a/b" "a/b";
  ss "repeat" "aaa" "aaaaaa";
  ss "repeat2" "aa" "baaa";
  ss "long-beginnings" "z" "a b c d e f g h i j k l m n o p q r s t u v w x y z";
  ss "single-char-mid" "b" "abc";
  ss "whole-longer" "abc" "abcabcabc";
  List.iter
    (fun f -> Printf.printf "normalize %.17g %s\n" f (bits (Fuzzy.normalize f)))
    [ neg_infinity; -1000.0; -100.0; -10.0; -1.0; -0.5; 0.0; 0.5; 1.0; 1.5; 2.0;
      infinity; nan ];
  List.iter
    (fun f -> Printf.printf "denormalize %.17g %s\n" f (bits (Fuzzy.denormalize f)))
    [ 0.0; -0.0; 0.001; 0.5; 0.99; 1.0; 1.5; 2.0; -1.0; infinity; nan ];
  let targets =
    [ [ Some "Switch session"; Some "Session"; Some "session.list" ];
      [ Some "New session"; Some "Session"; Some "session.new" ];
      [ Some "Open editor"; None; Some "prompt.editor" ];
      [ Some "session"; Some "session"; Some "session" ];
      [ None; None; None ]; [ Some ""; Some ""; Some "" ]; [] ]
  in
  let keys ks = ks in
  let score scores combined _ =
    match scores with
    | [ a; b; c ] -> (a *. 2.0) +. b +. c
    | _ -> combined
  in
  let show_go label ?threshold ?limit q =
    let r =
      Fuzzy.go ?threshold ?limit ~keys ~score_fn:score q targets
    in
    Printf.printf "%s [%s]\n" label
      (String.concat ";" (List.map string_of_int r))
  in
  show_go "go-session" "session";
  show_go "go-spaces" "ses new";
  show_go "go-spaces-rev" "new ses";
  show_go "go-limit1" ~limit:1 "session";
  show_go "go-limit0" ~limit:0 "session";
  show_go "go-limit-neg" ~limit:(-3) "session";
  show_go "go-threshold" ~threshold:3.99 "session";
  show_go "go-threshold-neg" ~threshold:(-1.0) "session";
  show_go "go-empty" "";
  show_go "go-nomatch" "zzz";
  (* ties: identical targets *)
  let ties = List.init 10 (fun _ -> [ Some "session" ]) in
  Printf.printf "go-ties [%s]\n"
    (String.concat ";"
       (List.map string_of_int
          (Fuzzy.go ~keys ~score_fn:(fun _ c _ -> c) "ses" ties)));
  Printf.printf "go-ties-limit3 [%s]\n"
    (String.concat ";"
       (List.map string_of_int
          (Fuzzy.go ~limit:3 ~keys ~score_fn:(fun _ c _ -> c) "ses" ties)));
  (* score_fn pathologies *)
  List.iter
    (fun (label, fn) ->
      Printf.printf "%s [%s]\n" label
        (String.concat ";"
           (List.map string_of_int
              (Fuzzy.go ~keys ~score_fn:fn "session" targets))))
    [ ("go-score0", fun _ _ _ -> 0.0);
      ("go-scorenan", fun _ _ _ -> nan);
      ("go-scoreneg", fun _ _ _ -> -5.0);
      ("go-scorebig", fun _ _ _ -> 100.0);
      ("go-scoreinf", fun _ _ _ -> infinity);
      ("go-score-index", fun _ _ i -> float_of_int (10 - i)) ];
  (* locale *)
  List.iter
    (fun (a, b) ->
      Printf.printf "locale %S %S %d base %d\n" a b
        (Fuzzy.locale_compare a b) (Fuzzy.locale_compare_base a b))
    [ ("a", "A"); ("A", "a"); ("ab", "aB"); ("aB", "Ab"); ("10", "9");
      ("~", "a"); ("_a", "-a"); ("Éclair", "eclair"); ("é", "e");
      ("\xff", "\xfe"); ("\xc0\x80", "\xff\xff"); ("", "a"); ("a", "");
      ("", ""); ("α", "β"); ("Α", "α"); ("a b", "a-b"); ("a/b", "a.b") ];
  Printf.printf "codepoints invalid [%s]\n"
    (String.concat ";"
       (List.map string_of_int (Fuzzy.codepoints "a\xffb🧭\xc0\x80")));
  Printf.printf "lowercase 130 [%s] 212a [%s]\n"
    (String.concat ";" (List.map string_of_int (Fuzzy.lowercase_cp 0x130)))
    (String.concat ";" (List.map string_of_int (Fuzzy.lowercase_cp 0x212A)));
  Printf.printf "remove_accents %S\n" (Fuzzy.remove_accents "Café İ Ø α\u{301}");
  Printf.printf "trim %S split [%s]\n" (Fuzzy.trim_js "\u{a0} x \u{3000}")
    (String.concat ";" (Fuzzy.split_js_whitespace "a b\u{a0}c  d"))
