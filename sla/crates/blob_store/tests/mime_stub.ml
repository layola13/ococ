(* Verbatim extraction: lib/mime.ml lines 1-111 (starts_with/ascii/contains_sub/detect_media_type). *)
(* Mime detection aligned with opencode packages/core/src/mime.ts,
   sharing the container sniffer from
   packages/ai/src/utils/media-type.ts (Media.detectMediaType) so
   attachments, reads and stored blobs agree. *)

let starts_with bytes prefix =
  let len = String.length bytes in
  let rec go i =
    i >= List.length prefix
    || (i < len && Char.code bytes.[i] = List.nth prefix i && go (i + 1))
  in
  go 0

let ascii bytes start stop =
  let len = String.length bytes in
  let stop = min stop len in
  if start >= stop then "" else String.sub bytes start (stop - start)

let contains_sub haystack needle =
  let hlen = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= hlen && (String.sub haystack i nlen = needle || go (i + 1))
  in
  nlen = 0 || go 0

(* ai/src/utils/media-type.ts detectMediaType *)
let detect_media_type bytes =
  let len = String.length bytes in
  if starts_with bytes [ 0x89; 0x50; 0x4e; 0x47; 0x0d; 0x0a; 0x1a; 0x0a ]
  then Some "image/png"
  else if starts_with bytes [ 0xff; 0xd8; 0xff ] then Some "image/jpeg"
  else if starts_with bytes [ 0x47; 0x49; 0x46; 0x38 ] then Some "image/gif"
  else if len >= 12 && ascii bytes 0 4 = "RIFF" then
    match ascii bytes 8 12 with
    | "WEBP" -> Some "image/webp"
    | "WAVE" -> Some "audio/wav"
    | "AVI " -> Some "video/x-msvideo"
    | _ -> None
  else if
    len >= 12 && ascii bytes 0 4 = "FORM"
    && (ascii bytes 8 12 = "AIFF" || ascii bytes 8 12 = "AIFC")
  then Some "audio/aiff"
  else if starts_with bytes [ 0x25; 0x50; 0x44; 0x46 ] then
    Some "application/pdf"
  else if len >= 12 && ascii bytes 4 8 = "ftyp" then begin
    (* AVIF, HEIC, QuickTime and M4A share MP4's container; the major
       brand tells them apart, and generic HEIF brands list
       avif/avis among the compatible brands that follow the minor
       version. *)
    let brand = ascii bytes 8 12 in
    let box_size =
      (Char.code bytes.[0] lsl 24)
      lor (Char.code bytes.[1] lsl 16)
      lor (Char.code bytes.[2] lsl 8)
      lor Char.code bytes.[3]
    in
    let box_end = min box_size len in
    let compatible =
      let count = (box_end - 16) / 4 in
      List.init (max 0 count) (fun index ->
          ascii bytes (16 + (index * 4)) (20 + (index * 4)))
    in
    let generic = brand = "mif1" || brand = "msf1" in
    if
      brand = "avif" || brand = "avis"
      || (generic && (List.mem "avif" compatible || List.mem "avis" compatible))
    then Some "image/avif"
    else if generic || List.mem brand [ "heic"; "heix"; "hevc"; "hevx" ] then
      Some "image/heic"
    else if brand = "qt  " then Some "video/quicktime"
    else if brand = "M4A " then Some "audio/mp4"
    else Some "video/mp4"
  end
  else if starts_with bytes [ 0x1a; 0x45; 0xdf; 0xa3 ] then
    (* EBML header; its DocType element (ID 0x4282) names WebM or
       Matroska within the first few dozen bytes. *)
    Some
      (if contains_sub (ascii bytes 4 64) "\x42\x82\x88matroska" then
         "video/x-matroska"
       else "video/webm")
  else if
    starts_with bytes [ 0x49; 0x44; 0x33 ]
    && len >= 4
    && Char.code bytes.[3] >= 2
    && Char.code bytes.[3] <= 4
  then Some "audio/mpeg"
  else if len >= 3 && Char.code bytes.[0] = 0xff then begin
    let b1 = Char.code bytes.[1] and b2 = Char.code bytes.[2] in
    (* AAC ADTS: a 12-bit sync and layer bits 00. *)
    if b1 land 0xf6 = 0xf0 then Some "audio/aac"
    else
      (* MPEG audio Layer II or III frame: an 11-bit sync, a defined
         version and a valid bitrate and sample rate. Layer I is
         left out because its header matches a UTF-16LE byte order
         mark. *)
      let layer = (b1 lsr 1) land 0x03 in
      if
        b1 land 0xe0 = 0xe0
        && (b1 lsr 3) land 0x03 <> 1
        && (layer = 1 || layer = 2)
        && b2 lsr 4 <> 0x0f
        && (b2 lsr 2) land 0x03 <> 0x03
      then Some "audio/mpeg"
      else None
  end
  else if starts_with bytes [ 0x4f; 0x67; 0x67; 0x53; 0x00 ] then
    (* An Ogg page; a Theora identification header in the first
       packet marks video. *)
    Some (if ascii bytes 28 35 = "\x80theora" then "video/ogg" else "audio/ogg")
  else if starts_with bytes [ 0x66; 0x4c; 0x61; 0x43 ] then Some "audio/flac"
  else None
