(* Stub face: verbatim extractions from the real module
   (unported dependency; see sla/GAPS.md AD3-tui_pixel-2). *)

(* verbatim lib/image_resize.ml 149-276 *)
let base64_value c =
  match c with
  | 'A' .. 'Z' -> Char.code c - Char.code 'A'
  | 'a' .. 'z' -> Char.code c - Char.code 'a' + 26
  | '0' .. '9' -> Char.code c - Char.code '0' + 52
  | '+' -> 62
  | '/' -> 63
  | _ -> -1

(* Strict enough for the original's base64ToBytes failure path: invalid
   characters or padding yield [None] (a DecodeError upstream). *)
let base64_decode text =
  let n = String.length text in
  if n mod 4 <> 0 then None
  else
    let padding =
      if n >= 2 && text.[n - 1] = '=' && text.[n - 2] = '=' then 2
      else if n >= 1 && text.[n - 1] = '=' then 1
      else 0
    in
    let buf = Buffer.create (n / 4 * 3) in
    let valid = ref true in
    let rec go i =
      if i < n then begin
        let last = i + 4 = n in
        let v j =
          let c = text.[i + j] in
          if c = '=' then
            if last && j >= 4 - padding then 0
            else begin
              valid := false;
              0
            end
          else
            let value = base64_value c in
            if value < 0 then valid := false;
            max 0 value
        in
        let a = v 0 and b = v 1 and c = v 2 and d = v 3 in
        Buffer.add_char buf (Char.chr ((a lsl 2) lor (b lsr 4)));
        if not (last && padding = 2) then
          Buffer.add_char buf (Char.chr (((b land 15) lsl 4) lor (c lsr 2)));
        if not (last && padding >= 1) then
          Buffer.add_char buf (Char.chr (((c land 3) lsl 6) lor d));
        go (i + 4)
      end
    in
    go 0;
    if !valid then Some (Buffer.contents buf) else None

(* ---------- dimensions (pure header parse) ---------- *)

let be16 s i = (Char.code s.[i] lsl 8) lor Char.code s.[i + 1]

let be32 s i =
  (Char.code s.[i] lsl 24)
  lor (Char.code s.[i + 1] lsl 16)
  lor (Char.code s.[i + 2] lsl 8)
  lor Char.code s.[i + 3]

let le16 s i = Char.code s.[i] lor (Char.code s.[i + 1] lsl 8)

let le24 s i =
  Char.code s.[i] lor (Char.code s.[i + 1] lsl 8) lor (Char.code s.[i + 2] lsl 16)

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

(* PNG IHDR / JPEG SOF / GIF logical screen / WebP VP8* / BMP DIB.
   [None] when the header does not carry dimensions; the engine probe
   is the fallback and the decode authority. *)
let dimensions bytes =
  let n = String.length bytes in
  if starts_with bytes "\x89PNG\r\n\x1a\n" && n >= 24 then
    Some (be32 bytes 16, be32 bytes 20)
  else if starts_with bytes "\xff\xd8" then begin
    let rec scan i =
      if i + 9 > n then None
      else if bytes.[i] <> '\xff' then None
      else
        let marker = Char.code bytes.[i + 1] in
        if marker = 0xd8 || marker = 0x01 || (marker >= 0xd0 && marker <= 0xd7)
        then scan (i + 2)
        else
          let length = be16 bytes (i + 2) in
          if
            (marker >= 0xc0 && marker <= 0xcf)
            && marker <> 0xc4 && marker <> 0xc8 && marker <> 0xcc
          then Some (be16 bytes (i + 7), be16 bytes (i + 5))
          else scan (i + 2 + length)
    in
    scan 2
  end
  else if (starts_with bytes "GIF87a" || starts_with bytes "GIF89a") && n >= 10
  then Some (le16 bytes 6, le16 bytes 8)
  else if
    n >= 30 && String.sub bytes 0 4 = "RIFF" && String.sub bytes 8 4 = "WEBP"
  then
    let kind = String.sub bytes 12 4 in
    if kind = "VP8X" then Some (le24 bytes 24 + 1, le24 bytes 27 + 1)
    else if kind = "VP8L" && n >= 25 then
      let bits =
        Char.code bytes.[21]
        lor (Char.code bytes.[22] lsl 8)
        lor (Char.code bytes.[23] lsl 16)
        lor (Char.code bytes.[24] lsl 24)
      in
      Some ((bits land 0x3fff) + 1, ((bits lsr 14) land 0x3fff) + 1)
    else if kind = "VP8 " && n >= 30 then
      Some (le16 bytes 26 land 0x3fff, le16 bytes 28 land 0x3fff)
    else None
  else if starts_with bytes "BM" && n >= 26 then
    let width =
      Char.code bytes.[18]
      lor (Char.code bytes.[19] lsl 8)
      lor (Char.code bytes.[20] lsl 16)
      lor (Char.code bytes.[21] lsl 24)
    in
    let height =
      Char.code bytes.[22]
      lor (Char.code bytes.[23] lsl 8)
      lor (Char.code bytes.[24] lsl 16)
      lor (Char.code bytes.[25] lsl 24)
    in
    Some (width, abs height)
  else None


(* decode_rgba: the real one shells out to ffmpeg (host
   surface). Scripted here through $TP_DECODE_SCRIPT, a file
   of "hexbytes=hexpixels" / "hexbytes=-" lines the oracle
   writes; the SLA harness injects the same table into
   TpHost.decodes (GAPS AD3-tui_pixel-3). *)
let hex_of_string s =
  let digits = "0123456789abcdef" in
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      Buffer.add_char buf digits.[Char.code c lsr 4];
      Buffer.add_char buf digits.[Char.code c land 15])
    s;
  Buffer.contents buf

let string_of_hex h =
  let value c =
    if c >= '0' && c <= '9' then Char.code c - Char.code '0'
    else if c >= 'a' && c <= 'f' then Char.code c - Char.code 'a' + 10
    else Char.code c - Char.code 'A' + 10
  in
  let buf = Buffer.create (String.length h / 2) in
  let rec go i =
    if i + 1 < String.length h then begin
      Buffer.add_char buf (Char.chr ((value h.[i] * 16) + value h.[i + 1]));
      go (i + 2)
    end
  in
  go 0;
  Buffer.contents buf

let decode_rgba bytes =
  match Sys.getenv_opt "TP_DECODE_SCRIPT" with
  | None -> None
  | Some path -> (
      try
        let ic = open_in path in
        let key = hex_of_string bytes in
        let rec go () =
          match input_line ic with
          | line -> (
              match String.index_opt line '=' with
              | Some i when String.sub line 0 i = key ->
                  let value =
                    String.sub line (i + 1) (String.length line - i - 1)
                  in
                  close_in ic;
                  if value = "-" then None else Some (string_of_hex value)
              | _ -> go ())
          | exception End_of_file ->
              close_in ic;
              None
        in
        go ()
      with _ -> None)
