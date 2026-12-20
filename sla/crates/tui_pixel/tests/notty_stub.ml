(* Stub face for Notty: a cell grid implementing the exact
   geometry/composition semantics the SLA port models
   (sla/GAPS.md AD3-tui_pixel-1). Real Notty images are
   opaque; this grid makes every cell observable so the
   oracle dump can be diffed against the SLA TpImage.

   Cell kinds: Void (transparent, I.void / padding),
   Cont (continuation of a wide grapheme), Text.
   Zero-width graphemes append to the previous cell.
   hcat/vcat align top/left with void padding; hsnap/vsnap
   crop or void-pad by alignment; </> is max-geometry
   overlay with the top non-void cell winning. *)

module A = struct
  type color = int (* packed rgb *)

  type t = { fg : color option; bg : color option; bold : bool }

  let empty = { fg = None; bg = None; bold = false }
  let fg color = { empty with fg = Some color }
  let bg color = { empty with bg = Some color }
  let st _style = { empty with bold = true }

  let ( ++ ) a b =
    {
      fg = (match b.fg with Some _ -> b.fg | None -> a.fg);
      bg = (match b.bg with Some _ -> b.bg | None -> a.bg);
      bold = a.bold || b.bold;
    }

  let rgb_888 ~r ~g ~b = (r lsl 16) lor (g lsl 8) lor b

  let bold = 1
end

module I = struct
  type cell =
    | Void
    | Cont of A.t
    | Text of A.t * string

  type t = { w : int; h : int; cells : cell array }

  let width image = image.w
  let height image = image.h

  let make w h =
    { w; h; cells = Array.make (max 0 (w * h)) Void }

  let get image x y =
    if x < 0 || y < 0 || x >= image.w || y >= image.h then Void
    else image.cells.((y * image.w) + x)

  let set image x y cell =
    if x >= 0 && y >= 0 && x < image.w && y < image.h then
      image.cells.((y * image.w) + x) <- cell

  let blit dst src dx dy =
    for y = 0 to src.h - 1 do
      for x = 0 to src.w - 1 do
        set dst (dx + x) (dy + y) (get src x y)
      done
    done

  let void w h = make w h

  let char attr c w h =
    let image = make w h in
    for y = 0 to h - 1 do
      for x = 0 to w - 1 do
        set image x y (Text (attr, String.make 1 c))
      done
    done;
    image

  let uchar attr u w h =
    let buf = Buffer.create 4 in
    Buffer.add_utf_8_uchar buf u;
    let text = Buffer.contents buf in
    let gw = max 1 (Tui_util.grapheme_width text) in
    let image = make w h in
    for y = 0 to h - 1 do
      let x = ref 0 in
      while !x < w do
        set image !x y (Text (attr, text));
        for dx = 1 to gw - 1 do
          set image (!x + dx) y (Cont attr)
        done;
        x := !x + gw
      done
    done;
    image

  let string attr text =
    let graphemes = Tui_util.graphemes text in
    let total =
      List.fold_left
        (fun acc g -> acc + Tui_util.grapheme_width g)
        0 graphemes
    in
    let image = make total 1 in
    let x = ref 0 in
    List.iter
      (fun g ->
        let w = Tui_util.grapheme_width g in
        if w <= 0 then begin
          if !x > 0 then begin
            match get image (!x - 1) 0 with
            | Text (a, s) -> set image (!x - 1) 0 (Text (a, s ^ g))
            | _ -> ()
          end
          else begin
            set image 0 0 (Text (attr, g));
            x := 1
          end
        end
        else begin
          set image !x 0 (Text (attr, g));
          for dx = 1 to w - 1 do
            set image (!x + dx) 0 (Cont attr)
          done;
          x := !x + w
        end)
      graphemes;
    image

  let hcat images =
    let w = List.fold_left (fun acc i -> acc + i.w) 0 images in
    let h = List.fold_left (fun acc i -> max acc i.h) 0 images in
    let out = make w h in
    let x = ref 0 in
    List.iter
      (fun image ->
        blit out image !x 0;
        x := !x + image.w)
      images;
    out

  let vcat images =
    let w = List.fold_left (fun acc i -> max acc i.w) 0 images in
    let h = List.fold_left (fun acc i -> acc + i.h) 0 images in
    let out = make w h in
    let y = ref 0 in
    List.iter
      (fun image ->
        blit out image 0 !y;
        y := !y + image.h)
      images;
    out

  let ( </> ) top bottom =
    let w = max top.w bottom.w in
    let h = max top.h bottom.h in
    let out = make w h in
    blit out bottom 0 0;
    for y = 0 to top.h - 1 do
      for x = 0 to top.w - 1 do
        match get top x y with
        | Void -> ()
        | cell -> set out x y cell
      done
    done;
    out

  type align = [ `Left | `Middle | `Right | `Top | `Bottom ]

  let offset align delta =
    match align with
    | `Left | `Top -> 0
    | `Middle -> delta / 2
    | `Right | `Bottom -> delta

  let hsnap ~align w image =
    let out = make w image.h in
    blit out image (offset align (w - image.w)) 0;
    out

  let vsnap ~align h image =
    let out = make image.w h in
    blit out image 0 (offset align (h - image.h));
    out

  let hcrop l r image =
    let w = max 0 (image.w - l - r) in
    let out = make w image.h in
    blit out image (-l) 0;
    out

  let vcrop t b image =
    let h = max 0 (image.h - t - b) in
    let out = make image.w h in
    blit out image 0 (-t);
    out

  let pad ?(l = 0) ?(r = 0) ?(t = 0) ?(b = 0) image =
    let out = make (image.w + l + r) (image.h + t + b) in
    blit out image l t;
    out
end

type image = I.t
