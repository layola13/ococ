(* Oracle probe for slice24 mime port: pin semantics of
   cat-sla/lib/mime.ml (copied verbatim to diff24/mime.ml)
   before porting. Counterexample-focused. *)
let opt = function None -> "None" | Some s -> "Some " ^ s
let dmt l b = Printf.printf "dmt %s = %s\n" l (opt (Mime.detect_media_type b))
let dm l b = Printf.printf "dm %s = %s\n" l (opt (Mime.detect_media b))
let det l b = Printf.printf "det %s = %s\n" l (Mime.detect b)
let ist l b = Printf.printf "ist %s = %b\n" l (Mime.is_text b)
let ext l p = Printf.printf "ext %s = %s\n" l (opt (Mime.extension_media_type p))
let mte l p = Printf.printf "mte %s = %s\n" l (opt (Mime.media_type_extension p))
let istx l p = Printf.printf "istx %s = %b\n" l (Mime.is_textual p)
let b64 l p = Printf.printf "b64 %s = %s\n" l (opt (Mime.detect_media_from_base64 p))

let bytes_of l = String.init (List.length l) (fun i -> Char.chr (List.nth l i))
let rep c n = String.make n c
let ftyp ?(size = 32) brand compat =
  let hdr =
    bytes_of
      [ (size lsr 24) land 255; (size lsr 16) land 255; (size lsr 8) land 255;
        size land 255 ]
    ^ "ftyp" ^ brand ^ "\x00\x00\x00\x00"
  in
  hdr ^ String.concat "" compat

let () =
  (* ftyp brand / compatible scan bounds *)
  dmt "ftyp-avif" (ftyp "avif" []);
  dmt "ftyp-avis" (ftyp "avis" []);
  dmt "ftyp-AVIF" (ftyp "AVIF" []);
  dmt "ftyp-mif1-none" (ftyp "mif1" [ "heic"; "mif1" ]);
  dmt "ftyp-mif1-avif0" (ftyp "mif1" [ "avif" ]);
  dmt "ftyp-msf1-avis1" (ftyp "msf1" [ "xxxx"; "avis" ]);
  dmt "ftyp-isom-avif-compat" (ftyp "isom" [ "avif" ]);
  dmt "ftyp-heic" (ftyp "heic" []);
  dmt "ftyp-hevx" (ftyp "hevx" []);
  dmt "ftyp-qt" (ftyp "qt  " []);
  dmt "ftyp-qt-nospace" (ftyp "qt\000\000" []);
  dmt "ftyp-M4A" (ftyp "M4A " []);
  dmt "ftyp-m4a-lower" (ftyp "m4a " []);
  dmt "ftyp-unknown" (ftyp "zzzz" []);
  dmt "ftyp-size16-compat-out" (ftyp ~size:16 "mif1" [ "avif" ]);
  dmt "ftyp-size19-compat-partial" (ftyp ~size:19 "mif1" [ "avif" ]);
  dmt "ftyp-size20-compat-in" (ftyp ~size:20 "mif1" [ "avif" ]);
  dmt "ftyp-size0" (ftyp ~size:0 "mif1" [ "avif" ]);
  dmt "ftyp-size-huge-trunc19"
    (String.sub (ftyp ~size:0x7fffffff "mif1" [ "avif" ]) 0 19);
  dmt "ftyp-size-huge-len20"
    (String.sub (ftyp ~size:0x7fffffff "mif1" [ "avif" ]) 0 20);
  dmt "ftyp-minor-is-avif"
    (bytes_of [ 0; 0; 0; 32 ] ^ "ftyp" ^ "mif1" ^ "avif" ^ "heic");
  dmt "ftyp-len11" (String.sub (ftyp "avif" []) 0 11);
  dmt "ftyp-len12" (String.sub (ftyp "avif" []) 0 12);
  (* RIFF / FORM: RIFF unknown returns None, no fallthrough *)
  dmt "riff-webp" "RIFF\x00\x00\x00\x00WEBP";
  dmt "riff-wave" "RIFF\x00\x00\x00\x00WAVE";
  dmt "riff-avi" "RIFF\x00\x00\x00\x00AVI ";
  dmt "riff-unknown" "RIFF\x00\x00\x00\x00XXXX";
  dmt "riff-ftyp-at4" "RIFFftypavif";
  dmt "riff-len11" "RIFF\x00\x00\x00\x00WEB";
  dmt "form-aiff" "FORM\x00\x00\x00\x00AIFF";
  dmt "form-aifc" "FORM\x00\x00\x00\x00AIFC";
  dmt "form-unknown" "FORM\x00\x00\x00\x00XXXX";
  dmt "form-ftyp-at4" "FORMftypavif";
  dmt "form-lower" "FORM\x00\x00\x00\x00aiff";
  (* EBML matroska window ascii 4..64, needle 11 bytes *)
  let ebml_at off =
    let b = Bytes.make 80 '\000' in
    Bytes.blit_string "\x1a\x45\xdf\xa3" 0 b 0 4;
    Bytes.blit_string "\x42\x82\x88matroska" 0 b off 11;
    Bytes.to_string b
  in
  List.iter
    (fun off -> dmt (Printf.sprintf "ebml-needle-%d" off) (ebml_at off))
    [ 3; 4; 5; 52; 53; 54; 60 ];
  dmt "ebml-plain" "\x1a\x45\xdf\xa3";
  dmt "ebml-webm-doctype" "\x1a\x45\xdf\xa3\x42\x82\x84webm";
  (* ID3 version bounds *)
  List.iter
    (fun v -> dmt (Printf.sprintf "id3-v%d" v) ("ID3" ^ String.make 1 (Char.chr v) ^ "\000\000"))
    [ 0; 1; 2; 3; 4; 5; 255 ];
  dmt "id3-len3" "ID3";
  dmt "id3-len4-v3" "ID3\x03";
  (* AAC vs MPEG layer *)
  List.iter
    (fun b1 ->
      dmt (Printf.sprintf "ff-%02x-00" b1) (bytes_of [ 0xff; b1; 0x00 ]);
      dmt (Printf.sprintf "ff-%02x-f0" b1) (bytes_of [ 0xff; b1; 0xf0 ]);
      dmt (Printf.sprintf "ff-%02x-0c" b1) (bytes_of [ 0xff; b1; 0x0c ]))
    [ 0xe0; 0xe2; 0xe4; 0xe6; 0xe8; 0xea; 0xec; 0xee; 0xf0; 0xf1; 0xf2; 0xf4;
      0xf6; 0xf8; 0xf9; 0xfa; 0xfb; 0xfc; 0xfd; 0xfe; 0xff; 0xd8; 0x00 ];
  dmt "ff-len2" "\xff\xfb";
  dmt "jpeg" "\xff\xd8\xff\xe0";
  (* Ogg theora offset 28 *)
  let ogg_at off =
    let b = Bytes.make 64 '\000' in
    Bytes.blit_string "OggS\000" 0 b 0 5;
    Bytes.blit_string "\x80theora" 0 b off 7;
    Bytes.to_string b
  in
  List.iter
    (fun off -> dmt (Printf.sprintf "ogg-theora-%d" off) (ogg_at off))
    [ 27; 28; 29 ];
  dmt "ogg-short" "OggS\000";
  dmt "ogg-no-version" "OggS\x01" ;
  dmt "flac" "fLaC";
  dmt "png" "\x89PNG\r\n\x1a\n";
  dmt "png-short" "\x89PNG\r\n\x1a";
  dmt "gif8x" "GIF8xx";
  dmt "pdf-nodash" "%PDF";
  dmt "pdf-dash" "%PDF-1.7";
  dmt "empty" "";
  (* detect_media: GIF exact, BMP, PDF dash, container filter *)
  dm "gif87" "GIF87a";
  dm "gif89" "GIF89a";
  dm "gif88" "GIF88a";
  dm "gif89-short" "GIF89";
  dm "gif8-only" "GIF8";
  let bmp dib pixels len =
    let b = Bytes.make len '\000' in
    Bytes.blit_string "BM" 0 b 0 2;
    let put off v =
      for i = 0 to 3 do
        Bytes.set b (off + i) (Char.chr ((v lsr (8 * i)) land 255))
      done
    in
    if len >= 18 then begin put 10 pixels; put 14 dib end;
    Bytes.to_string b
  in
  List.iter
    (fun dib ->
      dm (Printf.sprintf "bmp-dib%d-exact" dib) (bmp dib (14 + dib) 18);
      dm (Printf.sprintf "bmp-dib%d-shortpix" dib) (bmp dib (13 + dib) 18))
    [ 12; 16; 40; 52; 56; 64; 108; 124; 0; 13; 41; 125 ];
  dm "bmp-len17" (bmp 40 54 17);
  dm "bmp-pixels-huge" (bmp 40 0xffffffff 18);
  dm "bmp-pixels-zero" (bmp 40 0 18);
  dm "pdf-nodash" "%PDF";
  dm "pdf-dash" "%PDF-";
  dm "riff-wave-kept" "RIFF\x00\x00\x00\x00WAVE";
  dm "riff-webp" "RIFF\x00\x00\x00\x00WEBP";
  dm "form-aiff-kept" "FORM\x00\x00\x00\x00AIFF";
  dm "ftyp-heic-kept" (ftyp "heic" []);
  dm "ftyp-avif-kept" (ftyp "avif" []);
  (* embedded PDF *)
  let marker = "%\x80\x81\x82\x83" in
  dm "pdf-embed-basic" ("junk text\n%PDF-1.7\n" ^ marker ^ "\x00\x01\x02binary");
  dm "pdf-embed-whole-text" ("junk\n%PDF-1.7\n" ^ marker);
  dm "pdf-embed-no-marker" ("junk\n%PDF-1.7\nplain\x00binary");
  dm "pdf-embed-marker-3high" ("junk\n%PDF-1.7\n%\x80\x81\x82A\x00bin");
  dm "pdf-embed-ws-vtff" ("junk\n%PDF-1.7 \x0b\x0c\t" ^ marker ^ "\x00bin");
  dm "pdf-embed-version-12" ("junk\n%PDF-12.7\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-version-1x" ("junk\n%PDF-1.x\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-prefix-binary" ("\x00junk\n%PDF-1.7\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-prefix-controls"
    (rep '\x01' 10 ^ "ab\n%PDF-1.7\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-second-candidate"
    ("junk %PDF-1.7 no marker here %PDF-2.0\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-at-1000"
    (rep 'a' 1000 ^ "%PDF-1.7\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-at-1010"
    (rep 'a' 1010 ^ "%PDF-1.7\n" ^ marker ^ "\x00bin");
  dm "pdf-embed-marker-at-head-edge"
    (rep 'a' 1000 ^ "%PDF-1.7" ^ marker ^ "\x00bin");
  dm "pdf-embed-marker-past-head"
    (rep 'a' 1005 ^ "%PDF-1.7" ^ marker ^ "\x00bin");
  (* is_text UTF-8 + controls *)
  ist "empty" "";
  ist "nul" "a\000b";
  ist "ascii" "hello\t\n\x0b\x0c\r";
  ist "del" "a\x7fb";
  ist "esc" "\x1b[0m";
  List.iter
    (fun (l, s) -> ist l s)
    [ ("u2-ok", "\xc3\xa9"); ("u2-overlong-c0", "\xc0\x80");
      ("u2-overlong-c1", "\xc1\xbf"); ("u2-trunc", "\xc3");
      ("u2-trunc-badcont", "\xc3A"); ("u3-ok", "\xe2\x82\xac");
      ("u3-overlong", "\xe0\x80\x80"); ("u3-overlong-trunc", "\xe0\x80");
      ("u3-surrogate", "\xed\xa0\x80"); ("u3-surrogate-trunc", "\xed\xa0");
      ("u3-max-nonsurr", "\xed\x9f\xbf"); ("u4-ok", "\xf0\x9f\x98\x80");
      ("u4-overlong", "\xf0\x80\x80\x80"); ("u4-overlong-trunc", "\xf0\x80\x80");
      ("u4-max", "\xf4\x8f\xbf\xbf"); ("u4-too-big", "\xf4\x90\x80\x80");
      ("u4-too-big-trunc", "\xf4\x90\x80"); ("u4-f5", "\xf5\x80\x80\x80");
      ("cont-alone", "\x80"); ("ff", "\xff"); ("u2-then-ascii", "\xc3\xa9x");
      ("trunc-after-ascii", "abc\xe2\x82"); ("badcont-mid", "a\xe2A\x82") ];
  List.iter
    (fun (c, a) ->
      ist (Printf.sprintf "ctrl-%d-of-%d" c (c + a)) (rep '\x01' c ^ rep 'a' a))
    [ (0, 10); (3, 7); (30, 70); (31, 69); (1, 2); (3, 10); (6, 14); (7, 13) ];
  ist "ctrl-tab-not-counted" (rep '\t' 10);
  ist "ctrl-vt-not-counted" (rep '\x0b' 10);
  ist "ctrl-cr-not-counted" (rep '\r' 10);
  ist "ctrl-bs-counted" (rep '\x08' 10);
  ist "ctrl-so-counted" (rep '\x0e' 10);
  (* extension *)
  List.iter
    (fun p -> ext (Printf.sprintf "%S" p) p)
    [ "a.png"; "a.PNG"; "a.PnG"; "png"; "PNG"; ".png"; "..png"; "a.tar.gz";
      "a."; "."; ""; "a.png "; " a.png"; "dir.name/file"; "dir/a.b/c";
      "a.p ng"; "a.jpeg"; "a.jpg"; "a.heif"; "a.txt"; "a.md"; "a.csv";
      "a.mkv"; "a.mov"; "a.m4a"; "a.aif"; "a.aiff"; "a.unknown"; "/x/y.PDF";
      "a.png/x"; "a..png"; ".hidden"; "a.png." ];
  (* media_type_extension alias priority / essence *)
  List.iter
    (fun p -> mte (Printf.sprintf "%S" p) p)
    [ "audio/mp3"; "audio/m4a"; "audio/x-m4a"; "audio/webm"; "audio/wave";
      "audio/x-wav"; "audio/x-flac"; "audio/mpeg"; "audio/mp4"; "video/webm";
      "image/jpeg"; "audio/aiff"; "image/heif"; "text/plain"; "text/markdown";
      "text/csv"; "application/pdf"; "video/quicktime"; "video/x-matroska";
      " Audio/MP3 ; x=1"; "\x0baudio/mp3"; "audio/mp3\x0c"; "unknown/type";
      ""; "image/png;charset=binary"; "IMAGE/PNG" ];
  Printf.printf "essence vt = %S\n" (Mime.essence "\x0bText/Plain ; x");
  (* detect *)
  det "text" "hello";
  det "empty" "";
  det "binary" "\x00\x01";
  det "gif88-text" "GIF88a";
  (* detect_media_from_base64 *)
  b64 "png" "iVBORw0KGgo=";
  b64 "png-ws" "iVBO Rw0K\nGgo=";
  b64 "short3" "aGk";
  b64 "short4" "aGk=";
  b64 "empty" "";
  b64 "ws-only" "    ";
  b64 "jpeg" "/9j/4A==";
  b64 "gif89" "R0lGODlh";
  b64 "gif88" "R0lGODhh";
  b64 "pdf" "JVBERi0xLjc=";
  b64 "text" "aGVsbG8=";
  b64 "ws-250-then-png" (rep ' ' 250 ^ "iVBORw0KGgo=");
  b64 "ws-90-then-png" (rep ' ' 90 ^ "iVBORw0KGgo=");
  b64 "ws-96-then-png" (rep ' ' 96 ^ "iVBORw0KGgo=");
  b64 "invalid-chars" "!!!!";
  (* is_textual suffix bounds *)
  List.iter
    (fun p -> istx (Printf.sprintf "%S" p) p)
    [ ""; "text/"; "text"; "text/plain"; "Text/plain"; "text/plain; charset=x";
      "application/json"; "application/json; x"; "application/jsonx";
      "+json"; "x+json"; "a/b+json"; "json"; "application/xml"; "+xml";
      "x+xml"; "xml"; "application/javascript"; "application/x-javascript";
      "application/JavaScript"; "textx/plain"; "xtext/plain" ];
  Printf.printf "extensions count = %d\n" (List.length Mime.extensions);
  List.iter (fun (k, v) -> Printf.printf "extensions %s=%s\n" k v) Mime.extensions;
  List.iter (fun (k, v) -> Printf.printf "aliases %s=%s\n" k v) Mime.extension_aliases;
  Printf.printf "audio_video count = %d\n" (List.length Mime.audio_video);
  List.iter (Printf.printf "audio_video %s\n") Mime.audio_video;
  Printf.printf "file_media_type sniff-wins = %s\n"
    (opt (Mime.file_media_type "\x89PNG\r\n\x1a\n" "a.txt"));
  Printf.printf "file_media_type ext-fallback = %s\n"
    (opt (Mime.file_media_type "RIFF\x00\x00\x00\x00XXXX" "a.txt"));
  Printf.printf "file_media_type none = %s\n"
    (opt (Mime.file_media_type "\x00" "a.zzz"))
