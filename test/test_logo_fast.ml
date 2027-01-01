open Ocaml_opencode_lib

let strip_ansi s =
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i < String.length s then
      if s.[i] = '\027' then begin
        let rec skip j =
          if j < String.length s && s.[j] <> 'm' then skip (j + 1) else j + 1
        in
        go (skip i)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let contains hay needle =
  let n = String.length needle and h = String.length hay in
  let rec go i = i + n <= h && (String.sub hay i n = needle || go (i + 1)) in
  go 0

let check name cond =
  if not cond then failwith ("test_logo_fast: " ^ name)

let () =
  let state = Tui.create ~directory:"/tmp" (Session.create_new ()) in
  (* wide: badge on first row, logo geometry unchanged *)
  let wide = Tui.logo_block ~width:80 ~height:24 state in
  check "wide rows" (List.length wide = 4);
  check "wide badge" (contains (strip_ansi (List.nth wide 0)) "𝓯𝓪𝓼𝓽");
  check "wide badge red italic"
    (contains (List.nth wide 0) "38;2;225;6;0"
    && contains (List.nth wide 0) "\027[1;3;");
  check "wide width" (Tui.text_width (strip_ansi (List.nth wide 0)) = 80);
  check "logo width unchanged" (Tui.logo_width ~width:80 ~height:24 = 39);
  (* stacked narrow: badge still fits the 19-col form *)
  let stacked = Tui.logo_block ~width:30 ~height:24 state in
  check "stacked rows" (List.length stacked = 7);
  check "stacked badge" (contains (strip_ansi (List.nth stacked 3)) "𝓯𝓪𝓼𝓽");
  check "stacked width" (Tui.text_width (strip_ansi (List.nth stacked 3)) = 30);
  (* go form: too narrow for a badge, layout untouched *)
  let narrow = Tui.logo_block ~width:20 ~height:24 state in
  check "go rows" (List.length narrow = 3);
  check "go no badge"
    (not (List.exists (fun l -> contains (strip_ansi l) "𝓯") narrow));
  (* hidden under height 12, as before *)
  check "hidden" (Tui.logo_block ~width:80 ~height:11 state = []);
  (* openfast variant (/cxu-logo on): same geometry, FAST
     right half, badge fused away; off restores opencode *)
  Tui.set_logo_variant (Some true);
  let fast = Tui.logo_block ~width:80 ~height:24 state in
  check "openfast rows" (List.length fast = 4);
  check "openfast width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 80)
       fast);
  check "openfast badge"
    (contains (strip_ansi (List.nth fast 0)) "𝓯𝓪𝓼𝓽");
  check "openfast badge red"
    (contains (List.nth fast 0) "38;2;225;6;0");
  check "openfast no stray dot"
    (not (contains (strip_ansi (List.nth fast 0)) "▄"));
  check "openfast differs" (fast <> wide);
  let fast_stacked = Tui.logo_block ~width:30 ~height:24 state in
  check "openfast stacked rows" (List.length fast_stacked = 7);
  check "openfast stacked width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 30)
       fast_stacked);
  Tui.set_logo_variant (Some false);
  check "off restores"
    (Tui.logo_block ~width:80 ~height:24 state = wide);
  (* DIY logo (/cxu-logo set MYCODE): original geometry,
     left muted / right bold, red fast badge, live widths *)
  Tui.set_logo_custom (Some "MYCODE");
  let diy = Tui.logo_block ~width:80 ~height:24 state in
  check "diy rows" (List.length diy = 4);
  check "diy badge" (contains (strip_ansi (List.nth diy 0)) "𝓯𝓪𝓼𝓽");
  check "diy no stray dot"
    (not (contains (strip_ansi (List.nth diy 0)) "▄"));
  check "diy width"
    (List.for_all (fun l -> Tui.text_width (strip_ansi l) = 80) diy);
  check "diy differs" (diy <> wide && diy <> fast);
  check "diy logo_width" (Tui.logo_width ~width:80 ~height:24 = 29);
  let diy_stacked = Tui.logo_block ~width:30 ~height:24 state in
  check "diy stacked rows" (List.length diy_stacked = 7);
  check "diy stacked width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 30)
       diy_stacked);
  let diy_narrow = Tui.logo_block ~width:12 ~height:24 state in
  check "diy go rows" (List.length diy_narrow = 3);
  Tui.set_logo_custom (Some "AB");
  let diy_short = Tui.logo_block ~width:80 ~height:24 state in
  check "diy short rows" (List.length diy_short = 4);
  check "diy short width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 80)
       diy_short);
  (* codexultra: 10-char DIY, wide + stacked narrow *)
  Tui.set_logo_custom (Some "CODEXULTRA");
  let ultra = Tui.logo_block ~width:80 ~height:24 state in
  check "codexultra rows" (List.length ultra = 4);
  check "codexultra badge"
    (contains (strip_ansi (List.nth ultra 0)) "𝓯𝓪𝓼𝓽");
  check "codexultra no stray dot"
    (not (contains (strip_ansi (List.nth ultra 0)) "▄"));
  check "codexultra width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 80)
       ultra);
  check "codexultra logo_width"
    (Tui.logo_width ~width:80 ~height:24 = 49);
  let ultra_stacked = Tui.logo_block ~width:30 ~height:24 state in
  check "codexultra stacked rows" (List.length ultra_stacked = 7);
  check "codexultra stacked width"
    (List.for_all
       (fun l -> Tui.text_width (strip_ansi l) = 30)
       ultra_stacked);
  check "codexultra stacked badge"
    (contains (strip_ansi (List.nth ultra_stacked 3)) "𝓯𝓪𝓼𝓽");
  (* multi-word DIY (user 2027-01-01): space/- separates
     words, one-glyph gap, muted/bold alternate per word *)
  Tui.set_logo_custom (Some "OPEN ULTRA");
  let words = Tui.logo_block ~width:80 ~height:24 state in
  check "words rows" (List.length words = 4);
  check "words logo_width" (Tui.logo_width ~width:80 ~height:24 = 47);
  check "words gap"
    (contains (strip_ansi (List.nth words 1)) "█▀▀▄    █  █");
  check "words width"
    (List.for_all (fun l -> Tui.text_width (strip_ansi l) = 80) words);
  check "words badge" (contains (strip_ansi (List.nth words 0)) "𝓯𝓪𝓼𝓽");
  let words_stacked = Tui.logo_block ~width:30 ~height:24 state in
  check "words stacked rows" (List.length words_stacked = 7);
  check "words stacked badge"
    (contains (strip_ansi (List.nth words_stacked 3)) "𝓯𝓪𝓼𝓽");
  Tui.set_logo_custom (Some "CODEX-ULTRA");
  check "hyphen logo_width" (Tui.logo_width ~width:80 ~height:24 = 52);
  let hyphen = Tui.logo_block ~width:80 ~height:24 state in
  check "hyphen gap"
    (contains (strip_ansi (List.nth hyphen 1)) "    ");
  (* custom badge: script, 15-char class, positions *)
  Tui.set_logo_badge (Some (Some "base on opencode"));
  let badged = Tui.logo_block ~width:80 ~height:24 state in
  check "badge script"
    (contains (strip_ansi (List.nth badged 0)) "𝓫𝓪𝓼𝓮 𝓸𝓷 𝓸𝓹𝓮𝓷𝓬𝓸𝓭𝓮");
  check "badge red" (contains (List.nth badged 0) "38;2;225;6;0");
  check "badge width"
    (List.for_all (fun l -> Tui.text_width (strip_ansi l) = 80) badged);
  Tui.set_logo_badge_pos (Some "first");
  let first = Tui.logo_block ~width:80 ~height:24 state in
  let first_row = strip_ansi (List.nth first 0) in
  check "badge first"
    (contains first_row "𝓫𝓪𝓼𝓮"
    && Tui.text_width first_row = 80
    && (let rec lead i =
          if i < String.length first_row && first_row.[i] = ' ' then
            lead (i + 1)
          else i
        in
        lead 0 < 20));
  Tui.set_logo_badge_pos (Some "middle");
  let middle = Tui.logo_block ~width:80 ~height:24 state in
  check "badge middle"
    (contains (strip_ansi (List.nth middle 0)) "𝓫𝓪𝓼𝓮"
    && strip_ansi (List.nth middle 0) <> first_row);
  Tui.set_logo_badge_pos (Some "bottom");
  let bottom = Tui.logo_block ~width:80 ~height:24 state in
  check "badge bottom rows" (List.length bottom = 4);
  check "badge bottom last row"
    (contains (strip_ansi (List.nth bottom 3)) "𝓫𝓪𝓼𝓮");
  check "badge bottom top clean"
    (not (contains (strip_ansi (List.nth bottom 0)) "𝓫"));
  Tui.set_logo_badge_pos None;
  Tui.set_logo_badge (Some (Some ""));
  let hidden = Tui.logo_block ~width:80 ~height:24 state in
  check "badge hidden"
    (not (List.exists (fun l -> contains (strip_ansi l) "𝓫") hidden));
  Tui.set_logo_badge None;
  Tui.set_logo_variant (Some false);
  check "diy off restores"
    (Tui.logo_block ~width:80 ~height:24 state = wide);
  Tui.set_logo_variant None;
  print_endline "test_logo_fast ok"
