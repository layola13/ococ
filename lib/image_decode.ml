(* Pure-OCaml image decoding fallback for terminal preview.
   The pixel engine in Image_resize is ffmpeg; on machines without
   ffmpeg (Cloud Shell minimal images, lite installs) preview used
   to degrade to "No preview" even for PNG, the most common
   attachment format. This module decodes PNG (zlib/inflate +
   unfilter, color types 0/2/3/4/6, bit depths 1/2/4/8/16,
   non-interlaced and Adam7) and BMP (24/32bpp uncompressed)
   with no external dependency. JPEG/GIF/WebP still need ffmpeg;
   callers surface that degradation explicitly. *)

exception Bad

(* ---------- inflate (RFC 1951) ---------- *)

type bit_reader = { data : string; mutable pos : int; mutable bit : int }

let get_bit br =
  if br.pos >= String.length br.data then raise Bad;
  let byte = Char.code br.data.[br.pos] in
  let v = (byte lsr br.bit) land 1 in
  br.bit <- br.bit + 1;
  if br.bit = 8 then begin
    br.bit <- 0;
    br.pos <- br.pos + 1
  end;
  v

let get_bits br n =
  let v = ref 0 in
  for i = 0 to n - 1 do
    v := !v lor (get_bit br lsl i)
  done;
  !v

type huffman = { counts : int array; symbols : int array }

let huffman_of_lengths lengths =
  let counts = Array.make 16 0 in
  Array.iter (fun l -> if l > 0 then counts.(l) <- counts.(l) + 1) lengths;
  let offs = Array.make 16 0 in
  for i = 1 to 14 do
    offs.(i + 1) <- offs.(i) + counts.(i)
  done;
  let total = Array.fold_left ( + ) 0 counts in
  let symbols = Array.make total 0 in
  Array.iteri
    (fun sym l ->
      if l > 0 then begin
        symbols.(offs.(l)) <- sym;
        offs.(l) <- offs.(l) + 1
      end)
    lengths;
  { counts; symbols }

let huffman_decode br h =
  let code = ref 0 in
  let first = ref 0 in
  let index = ref 0 in
  let result = ref None in
  for len = 1 to 15 do
    if !result = None then begin
      code := (!code lsl 1) lor get_bit br;
      let count = h.counts.(len) in
      if !code - !first < count then
        result := Some h.symbols.(!index + (!code - !first))
      else begin
        index := !index + count;
        first := (!first + count) lsl 1
      end
    end
  done;
  match !result with Some s -> s | None -> raise Bad

let length_base =
  [| 3; 4; 5; 6; 7; 8; 9; 10; 11; 13; 15; 17; 19; 23; 27; 31; 35; 43; 51;
     59; 67; 83; 99; 115; 131; 163; 195; 227; 258 |]

let length_extra =
  [| 0; 0; 0; 0; 0; 0; 0; 0; 1; 1; 1; 1; 2; 2; 2; 2; 3; 3; 3; 3; 4; 4; 4;
     4; 5; 5; 5; 5; 0 |]

let dist_base =
  [| 1; 2; 3; 4; 5; 7; 9; 13; 17; 25; 33; 49; 65; 97; 129; 193; 257; 385;
     513; 769; 1025; 1537; 2049; 3073; 4097; 6145; 8193; 12289; 16385;
     24577 |]

let dist_extra =
  [| 0; 0; 0; 0; 1; 1; 2; 2; 3; 3; 4; 4; 5; 5; 6; 6; 7; 7; 8; 8; 9; 9; 10;
     10; 11; 11; 12; 12; 13; 13 |]

let inflate data ~expected =
  let br = { data; pos = 0; bit = 0 } in
  let out = Buffer.create (max 1024 expected) in
  let rec block () =
    let bfinal = get_bits br 1 in
    let btype = get_bits br 2 in
    (match btype with
     | 0 ->
         (* stored *)
         if br.bit <> 0 then begin
           br.bit <- 0;
           br.pos <- br.pos + 1
         end;
         if br.pos + 4 > String.length data then raise Bad;
         let len =
           Char.code data.[br.pos] lor (Char.code data.[br.pos + 1] lsl 8)
         in
         br.pos <- br.pos + 4;
         if br.pos + len > String.length data then raise Bad;
         Buffer.add_substring out data br.pos len;
         br.pos <- br.pos + len
     | 1 | 2 ->
         let lit, dist =
           if btype = 1 then begin
             let lit_lengths = Array.make 288 8 in
             for i = 144 to 255 do lit_lengths.(i) <- 9 done;
             for i = 256 to 279 do lit_lengths.(i) <- 7 done;
             (huffman_of_lengths lit_lengths,
              huffman_of_lengths (Array.make 30 5))
           end
           else begin
             let hlit = get_bits br 5 + 257 in
             let hdist = get_bits br 5 + 1 in
             let hclen = get_bits br 4 + 4 in
             let order =
               [| 16; 17; 18; 0; 8; 7; 9; 6; 10; 5; 11; 4; 12; 3; 13; 2; 14;
                  1; 15 |]
             in
             let code_lengths = Array.make 19 0 in
             for i = 0 to hclen - 1 do
               code_lengths.(order.(i)) <- get_bits br 3
             done;
             let code_huff = huffman_of_lengths code_lengths in
             let lengths = Array.make (hlit + hdist) 0 in
             let i = ref 0 in
             while !i < hlit + hdist do
               let sym = huffman_decode br code_huff in
               if sym < 16 then begin
                 lengths.(!i) <- sym;
                 incr i
               end
               else if sym = 16 then begin
                 if !i = 0 then raise Bad;
                 let prev = lengths.(!i - 1) in
                 let repeat = 3 + get_bits br 2 in
                 for _ = 1 to repeat do
                   if !i >= hlit + hdist then raise Bad;
                   lengths.(!i) <- prev;
                   incr i
                 done
               end
               else if sym = 17 then begin
                 let repeat = 3 + get_bits br 3 in
                 i := !i + repeat;
                 if !i > hlit + hdist then raise Bad
               end
               else begin
                 let repeat = 11 + get_bits br 7 in
                 i := !i + repeat;
                 if !i > hlit + hdist then raise Bad
               end
             done;
             ( huffman_of_lengths (Array.sub lengths 0 hlit),
               huffman_of_lengths (Array.sub lengths hlit hdist) )
           end
         in
         let rec symbols () =
           let sym = huffman_decode br lit in
           if sym < 256 then begin
             Buffer.add_char out (Char.chr sym);
             symbols ()
           end
           else if sym = 256 then ()
           else begin
             let idx = sym - 257 in
             if idx >= 29 then raise Bad;
             let length =
               length_base.(idx) + get_bits br length_extra.(idx)
             in
             let dsym = huffman_decode br dist in
             if dsym >= 30 then raise Bad;
             let distance =
               dist_base.(dsym) + get_bits br dist_extra.(dsym)
             in
             let start = Buffer.length out - distance in
             if start < 0 then raise Bad;
             for k = 0 to length - 1 do
               Buffer.add_char out (Buffer.nth out (start + k))
             done;
             symbols ()
           end
         in
         symbols ()
     | _ -> raise Bad);
    if bfinal = 0 then block ()
  in
  block ();
  Buffer.contents out

(* zlib wrapper: 2 header bytes, deflate stream, adler32 tail. *)
let unzlib data ~expected =
  if String.length data < 2 then raise Bad;
  inflate (String.sub data 2 (String.length data - 2)) ~expected

(* ---------- PNG ---------- *)

let be32 s i =
  (Char.code s.[i] lsl 24)
  lor (Char.code s.[i + 1] lsl 16)
  lor (Char.code s.[i + 2] lsl 8)
  lor Char.code s.[i + 3]

let channels_of = function
  | 0 -> 1
  | 2 -> 3
  | 3 -> 1
  | 4 -> 2
  | 6 -> 4
  | _ -> raise Bad

let paeth a b c =
  let p = a + b - c in
  let pa = abs (p - a) and pb = abs (p - b) and pc = abs (p - c) in
  if pa <= pb && pa <= pc then a else if pb <= pc then b else c

(* Unfilter one pass and expand samples to RGBA into [out] at the
   pass pixel positions given by (x0,y0,dx,dy). *)
let png_pass ~raw ~offset ~width ~height ~channels ~depth ~color_type ~palette
    ~trns ~out ~full_width ~x0 ~y0 ~dx ~dy =
  let bits_per_pixel = channels * depth in
  let row_bytes = (width * bits_per_pixel + 7) / 8 in
  let bpp = max 1 (bits_per_pixel / 8) in
  let prev = Bytes.make row_bytes '\x00' in
  let pos = ref offset in
  let sample row x channel =
    (* returns 8-bit sample *)
    if depth = 8 then Char.code (Bytes.get row ((x * channels) + channel))
    else if depth = 16 then
      Char.code (Bytes.get row (((x * channels) + channel) * 2))
    else begin
      (* sub-byte: only single channel *)
      let bit_index = x * depth in
      let byte = Char.code (Bytes.get row (bit_index / 8)) in
      let shift = 8 - depth - (bit_index mod 8) in
      let mask = (1 lsl depth) - 1 in
      let v = (byte lsr shift) land mask in
      v * 255 / mask
    end
  in
  for py = 0 to height - 1 do
    if !pos + 1 + row_bytes > String.length raw then raise Bad;
    let filter = Char.code raw.[!pos] in
    let row = Bytes.of_string (String.sub raw (!pos + 1) row_bytes) in
    pos := !pos + 1 + row_bytes;
    for i = 0 to row_bytes - 1 do
      let left = if i >= bpp then Char.code (Bytes.get row (i - bpp)) else 0 in
      let up = Char.code (Bytes.get prev i) in
      let up_left =
        if i >= bpp then Char.code (Bytes.get prev (i - bpp)) else 0
      in
      let v = Char.code (Bytes.get row i) in
      let recon =
        match filter with
        | 0 -> v
        | 1 -> v + left
        | 2 -> v + up
        | 3 -> v + ((left + up) / 2)
        | 4 -> v + paeth left up up_left
        | _ -> raise Bad
      in
      Bytes.set row i (Char.chr (recon land 0xff))
    done;
    Bytes.blit row 0 prev 0 row_bytes;
    let fy = y0 + (py * dy) in
    for px = 0 to width - 1 do
      let fx = x0 + (px * dx) in
      let o = ((fy * full_width) + fx) * 4 in
      let r, g, b, a =
        match color_type with
        | 0 ->
            let v = sample row px 0 in
            (v, v, v, 255)
        | 4 ->
            let v = sample row px 0 in
            (v, v, v, sample row px 1)
        | 2 -> (sample row px 0, sample row px 1, sample row px 2, 255)
        | 6 ->
            (sample row px 0, sample row px 1, sample row px 2,
             sample row px 3)
        | 3 ->
            let index =
              if depth = 8 then Char.code (Bytes.get row px)
              else begin
                let bit_index = px * depth in
                let byte = Char.code (Bytes.get row (bit_index / 8)) in
                let shift = 8 - depth - (bit_index mod 8) in
                (byte lsr shift) land ((1 lsl depth) - 1)
              end
            in
            if (index + 1) * 3 > String.length palette then raise Bad;
            let alpha =
              if index < String.length trns then Char.code trns.[index]
              else 255
            in
            ( Char.code palette.[index * 3],
              Char.code palette.[(index * 3) + 1],
              Char.code palette.[(index * 3) + 2],
              alpha )
        | _ -> raise Bad
      in
      Bytes.set out o (Char.chr r);
      Bytes.set out (o + 1) (Char.chr g);
      Bytes.set out (o + 2) (Char.chr b);
      Bytes.set out (o + 3) (Char.chr a)
    done
  done;
  !pos

let decode_png bytes =
  try
    let n = String.length bytes in
    if n < 8 || String.sub bytes 0 8 <> "\x89PNG\r\n\x1a\n" then raise Bad;
    let width = ref 0 and height = ref 0 in
    let depth = ref 8 and color_type = ref 6 and interlace = ref 0 in
    let palette = ref "" and trns = ref "" in
    let idat = Buffer.create 65536 in
    let pos = ref 8 in
    while !pos + 8 <= n do
      let length = be32 bytes !pos in
      let kind = String.sub bytes (!pos + 4) 4 in
      let data_start = !pos + 8 in
      if data_start + length > n then raise Bad;
      (match kind with
       | "IHDR" ->
           width := be32 bytes data_start;
           height := be32 bytes (data_start + 4);
           depth := Char.code bytes.[data_start + 8];
           color_type := Char.code bytes.[data_start + 9];
           interlace := Char.code bytes.[data_start + 12]
       | "PLTE" -> palette := String.sub bytes data_start length
       | "tRNS" -> trns := String.sub bytes data_start length
       | "IDAT" -> Buffer.add_substring idat bytes data_start length
       | "IEND" -> pos := n
       | _ -> ());
      if kind <> "IEND" then pos := data_start + length + 4
    done;
    if !width <= 0 || !height <= 0 || !width > 16384 || !height > 16384
       || !width * !height > 64_000_000
    then raise Bad;
    let channels = channels_of !color_type in
    let out = Bytes.make (!width * !height * 4) '\xff' in
    let expected =
      (!height * (1 + ((!width * channels * !depth + 7) / 8))) + 1024
    in
    let raw = unzlib (Buffer.contents idat) ~expected in
    if !interlace = 0 then
      ignore
        (png_pass ~raw ~offset:0 ~width:!width ~height:!height ~channels
           ~depth:!depth ~color_type:!color_type ~palette:!palette
           ~trns:!trns ~out ~full_width:!width ~x0:0 ~y0:0 ~dx:1 ~dy:1)
    else if !interlace = 1 then begin
      let passes =
        [ (0, 0, 8, 8); (4, 0, 8, 8); (0, 4, 4, 8); (2, 0, 4, 4);
          (0, 2, 2, 4); (1, 0, 2, 2); (0, 1, 1, 2) ]
      in
      let offset = ref 0 in
      List.iter
        (fun (x0, y0, dx, dy) ->
          let pw = max 0 ((!width - x0 + dx - 1) / dx) in
          let ph = max 0 ((!height - y0 + dy - 1) / dy) in
          if pw > 0 && ph > 0 then
            offset :=
              png_pass ~raw ~offset:!offset ~width:pw ~height:ph ~channels
                ~depth:!depth ~color_type:!color_type ~palette:!palette
                ~trns:!trns ~out ~full_width:!width ~x0 ~y0 ~dx ~dy)
        passes
    end
    else raise Bad;
    Some (!width, !height, Bytes.to_string out)
  with Bad | Invalid_argument _ -> None

(* ---------- BMP (uncompressed 24/32bpp) ---------- *)

let le16 s i = Char.code s.[i] lor (Char.code s.[i + 1] lsl 8)

let le32 s i =
  Char.code s.[i]
  lor (Char.code s.[i + 1] lsl 8)
  lor (Char.code s.[i + 2] lsl 16)
  lor (Char.code s.[i + 3] lsl 24)

let decode_bmp bytes =
  try
    let n = String.length bytes in
    if n < 54 || String.sub bytes 0 2 <> "BM" then raise Bad;
    let data_offset = le32 bytes 10 in
    let width = le32 bytes 18 in
    let raw_height = le32 bytes 22 in
    let bpp = le16 bytes 28 in
    let compression = le32 bytes 30 in
    if compression <> 0 || (bpp <> 24 && bpp <> 32) then raise Bad;
    let height = abs raw_height in
    if width <= 0 || height <= 0 || width * height > 64_000_000 then
      raise Bad;
    let stride = ((width * bpp + 31) / 32) * 4 in
    let out = Bytes.make (width * height * 4) '\xff' in
    for y = 0 to height - 1 do
      let src_y = if raw_height > 0 then height - 1 - y else y in
      let row = data_offset + (src_y * stride) in
      if row + (width * (bpp / 8)) > n then raise Bad;
      for x = 0 to width - 1 do
        let i = row + (x * (bpp / 8)) in
        let o = ((y * width) + x) * 4 in
        Bytes.set out o bytes.[i + 2];
        Bytes.set out (o + 1) bytes.[i + 1];
        Bytes.set out (o + 2) bytes.[i];
        Bytes.set out (o + 3) (if bpp = 32 then bytes.[i + 3] else '\xff')
      done
    done;
    Some (width, height, Bytes.to_string out)
  with Bad | Invalid_argument _ -> None

(* Decode to (width, height, RGBA). None for formats that still
   need the ffmpeg engine (JPEG/GIF/WebP) or corrupt data. *)
let decode_rgba bytes =
  match decode_png bytes with
  | Some _ as r -> r
  | None -> decode_bmp bytes
