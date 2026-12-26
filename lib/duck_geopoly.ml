(* Duck_geopoly: sqlite geopoly polygon semantics
   (duck-db phase 216).

   The local sqlite3 has no geopoly module
   (SQLITE_ENABLE_GEOPOLY off), so these semantics are
   implemented from the sqlite geopoly documentation
   and pinned by synthetic fixtures in
   test_duck_phase216, not by a differential oracle.

   A polygon is a sequence of at least three vertexes
   with float32 coordinates, implicitly closed (the
   last vertex connects back to the first; the GeoJSON
   closing repeat is not stored).  Counter-clockwise
   winding is the documented convention; the scalar
   functions themselves mostly ignore winding, except
   that [area] is signed (negative for clockwise).

   Binary form: a 4-byte header -- flag byte (0 =
   big-endian coordinates, 1 = little-endian; any
   other value is not a polygon), then the vertex
   count as a 3-byte big-endian integer -- followed by
   2*n float32 coordinates (x, y per vertex) in the
   flagged byte order.  The blob length must match
   exactly and hold at least three vertexes.  Output
   blobs are little-endian (flag 1), byte-identical to
   what sqlite on a little-endian host produces; a
   big-endian input blob re-emits little-endian, as
   sqlite's decode-to-native does.

   GeoJSON form: an array of at least four vertexes,
   each an array of at least two numbers (extra
   numbers are parsed and discarded), first and last
   vertex identical after float32 rounding.  The
   parser is sqlite's lenient one: whitespace and a
   trailing comma are accepted, numbers are JSON
   numbers without a leading [+], leading zero, bare
   fraction or trailing dot.  A TEXT value is only
   ever read as GeoJSON and a BLOB value only as the
   binary form; every other type is not a polygon.

   The [geopoly_*] wrappers mirror the SQL functions:
   [None] is SQL NULL (invalid polygon input).
   Numeric parameters coerce as sqlite3_value_double /
   sqlite3_value_int do. *)

type polygon = (float * float) array

type value =
  | Null
  | Int of int64
  | Float of float
  | Text of string
  | Blob of string

(* float32 rounding: coordinates and the intermediate
   products sqlite computes in [float] *)
let f32 f = Int32.float_of_bits (Int32.bits_of_float f)

let vertex_count p = Array.length p

(* ---- binary form ---- *)

let parse_blob s =
  let n = String.length s in
  if n < 4 + 24 then None
  else
    let flag = Char.code s.[0] in
    let count =
      (Char.code s.[1] lsl 16)
      lor (Char.code s.[2] lsl 8)
      lor Char.code s.[3]
    in
    if (flag <> 0 && flag <> 1) || 4 + (8 * count) <> n
    then None
    else
      let coord i =
        let pos = 4 + (4 * i) in
        let byte k = Int32.of_int (Char.code s.[pos + k]) in
        let bits =
          if flag = 1 then
            Int32.logor (byte 0)
              (Int32.logor
                 (Int32.shift_left (byte 1) 8)
                 (Int32.logor
                    (Int32.shift_left (byte 2) 16)
                    (Int32.shift_left (byte 3) 24)))
          else
            Int32.logor (byte 3)
              (Int32.logor
                 (Int32.shift_left (byte 2) 8)
                 (Int32.logor
                    (Int32.shift_left (byte 1) 16)
                    (Int32.shift_left (byte 0) 24)))
        in
        Int32.float_of_bits bits
      in
      Some
        (Array.init count (fun i ->
             (coord (2 * i), coord ((2 * i) + 1))))

let to_blob p =
  let n = Array.length p in
  let buf = Buffer.create (4 + (8 * n)) in
  Buffer.add_char buf '\001';
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff));
  Array.iter
    (fun (x, y) ->
      List.iter
        (fun f ->
          let bits = Int32.bits_of_float (f32 f) in
          for k = 0 to 3 do
            Buffer.add_char buf
              (Char.chr
                 (Int32.to_int
                    (Int32.logand
                       (Int32.shift_right_logical bits
                          (8 * k))
                       0xffl)))
          done)
        [ x; y ])
    p;
  Buffer.contents buf

(* ---- GeoJSON form ---- *)

let is_space c =
  c = ' ' || c = '\t' || c = '\n' || c = '\r'
  || c = '\x0b' || c = '\x0c'

let parse_json s =
  let n = String.length s in
  let pos = ref 0 in
  let peek () = if !pos < n then s.[!pos] else '\000' in
  let skip_space () =
    while !pos < n && is_space s.[!pos] do
      incr pos
    done;
    peek ()
  in
  (* one JSON number, sqlite's grammar; on success the
     float32 value and the position past the number *)
  let parse_number () =
    ignore (skip_space ());
    let start = !pos in
    let i = ref start in
    let at j = if j < n then s.[j] else '\000' in
    if at !i = '-' then incr i;
    (* a leading zero may not be followed by a digit *)
    if at !i = '0' && at (!i + 1) >= '0' && at (!i + 1) <= '9'
    then None
    else begin
      let seen_dp = ref false in
      let seen_e = ref false in
      let bad = ref false in
      let stop = ref false in
      while not !stop && not !bad do
        let c = at !i in
        if c >= '0' && c <= '9' then incr i
        else if c = '.' then begin
          if !i = start || at (!i - 1) = '-' || !seen_dp
          then bad := true
          else begin
            seen_dp := true;
            incr i
          end
        end
        else if c = 'e' || c = 'E' then begin
          if !i = start || at (!i - 1) < '0' || !seen_e
          then bad := true
          else begin
            seen_dp := true;
            seen_e := true;
            incr i;
            if at !i = '+' || at !i = '-' then incr i;
            if at !i < '0' || at !i > '9' then bad := true
          end
        end
        else stop := true
      done;
      if !bad || !i = start || at (!i - 1) < '0' then None
      else begin
        let text = String.sub s start (!i - start) in
        match float_of_string_opt text with
        | Some f ->
            pos := !i;
            Some (f32 f)
        | None -> None
      end
    end
  in
  if skip_space () <> '[' then None
  else begin
    incr pos;
    let vertexes = ref [] in
    let failed = ref false in
    let more = ref true in
    while !more && not !failed do
      if skip_space () <> '[' then more := false
      else begin
        incr pos;
        let coords = ref [] in
        let count = ref 0 in
        let vertex_done = ref false in
        while not !vertex_done && not !failed do
          match parse_number () with
          | None -> vertex_done := true
          | Some v ->
              incr count;
              if !count <= 2 then coords := v :: !coords;
              let c = skip_space () in
              incr pos;
              if c = ',' then ()
              else if c = ']' && !count >= 2 then
                vertex_done := true
              else failed := true
        done;
        if not !failed then begin
          (match List.rev !coords with
           | [ x; y ] -> vertexes := (x, y) :: !vertexes
           | _ -> ());
          if skip_space () = ',' then begin
            incr pos;
            (* a trailing comma before the closing
               bracket is accepted, as in sqlite *)
            if skip_space () = ']' then more := false
          end
          else more := false
        end
      end
    done;
    if !failed then None
    else
      let vertexes = List.rev !vertexes in
      if skip_space () <> ']' then None
      else begin
        incr pos;
        if skip_space () <> '\000' then None
        else
          match vertexes with
          | first :: _ when List.length vertexes >= 4 ->
              let last =
                List.nth vertexes (List.length vertexes - 1)
              in
              if first <> last then None
              else
                Some
                  (Array.of_list
                     (List.filteri
                        (fun i _ ->
                          i < List.length vertexes - 1)
                        vertexes))
          | _ -> None
      end
  end

let parse_value = function
  | Blob s -> parse_blob s
  | Text s -> parse_json s
  | Null | Int _ | Float _ -> None

(* ---- numeric coercion (sqlite3_value_double/int) ---- *)

(* numeric prefix parse: leading whitespace, sign,
   digits/fraction/exponent prefix; no digits is 0 *)
let double_of_text s =
  let n = String.length s in
  let i = ref 0 in
  while !i < n && is_space s.[!i] do
    incr i
  done;
  let start = !i in
  if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
  let digits = ref 0 in
  while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
    incr i;
    incr digits
  done;
  if !i < n && s.[!i] = '.' then begin
    incr i;
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
      incr i;
      incr digits
    done
  end;
  if !digits = 0 then 0.0
  else begin
    if !i < n && (s.[!i] = 'e' || s.[!i] = 'E') then begin
      let j = ref (!i + 1) in
      if !j < n && (s.[!j] = '+' || s.[!j] = '-') then incr j;
      let exp_digits = ref 0 in
      while !j < n && s.[!j] >= '0' && s.[!j] <= '9' do
        incr j;
        incr exp_digits
      done;
      if !exp_digits > 0 then i := !j
    end;
    match
      float_of_string_opt (String.sub s start (!i - start))
    with
    | Some f -> f
    | None -> 0.0
  end

let value_double = function
  | Null -> 0.0
  | Int i -> Int64.to_float i
  | Float f -> if Float.is_nan f then 0.0 else f
  | Text s | Blob s -> double_of_text s

let value_int64 = function
  | Null -> 0L
  | Int i -> i
  | Float f ->
      if Float.is_nan f then 0L
      else if f >= 9223372036854775808.0 then Int64.max_int
      else if f < -9223372036854775808.0 then Int64.min_int
      else Int64.of_float f
  | Text s | Blob s ->
      (* integer prefix: whitespace, sign, digits only *)
      let n = String.length s in
      let i = ref 0 in
      while !i < n && is_space s.[!i] do
        incr i
      done;
      let neg =
        if !i < n && (s.[!i] = '+' || s.[!i] = '-') then begin
          let neg = s.[!i] = '-' in
          incr i;
          neg
        end
        else false
      in
      let acc = ref 0L in
      let any = ref false in
      while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
        any := true;
        let d = Int64.of_int (Char.code s.[!i] - 48) in
        acc :=
          if !acc > 922337203685477580L
             || (!acc = 922337203685477580L && d > 7L)
          then Int64.max_int
          else Int64.add (Int64.mul !acc 10L) d;
        incr i
      done;
      if not !any then 0L
      else if neg then
        if !acc = Int64.max_int then Int64.min_int
        else Int64.neg !acc
      else !acc

(* sqlite3_value_int: the int64 truncated to 32 bits *)
let value_int v = Int64.to_int (Int64.of_int32
                                   (Int64.to_int32
                                      (value_int64 v)))

(* ---- rendering ---- *)

(* sqlite printf %!g: 6 significant digits, always a
   decimal point, -0 renders as 0.0, Inf as Inf *)
let render_g_alt f =
  if Float.is_nan f then "NaN"
  else if f = Float.infinity then "Inf"
  else if f = Float.neg_infinity then "-Inf"
  else
    let f = if f = 0.0 then 0.0 else f in
    let s = Printf.sprintf "%.6g" f in
    match String.index_opt s 'e' with
    | Some i ->
        let mantissa = String.sub s 0 i in
        let rest = String.sub s i (String.length s - i) in
        if String.contains mantissa '.' then s
        else mantissa ^ ".0" ^ rest
    | None -> if String.contains s '.' then s else s ^ ".0"

(* sqlite printf %g *)
let render_g f =
  if Float.is_nan f then "NaN"
  else if f = Float.infinity then "Inf"
  else if f = Float.neg_infinity then "-Inf"
  else
    let f = if f = 0.0 then 0.0 else f in
    Printf.sprintf "%.6g" f

let to_json p =
  let buf = Buffer.create 64 in
  Buffer.add_char buf '[';
  Array.iter
    (fun (x, y) ->
      Buffer.add_string buf
        (Printf.sprintf "[%s,%s],"
           (render_g_alt x) (render_g_alt y)))
    p;
  let x, y = p.(0) in
  Buffer.add_string buf
    (Printf.sprintf "[%s,%s]]"
       (render_g_alt x) (render_g_alt y));
  Buffer.contents buf

let to_svg p attrs =
  let buf = Buffer.create 64 in
  Buffer.add_string buf "<polyline points=";
  let sep = ref '\'' in
  Array.iter
    (fun (x, y) ->
      Buffer.add_string buf
        (Printf.sprintf "%c%s,%s" !sep
           (render_g x) (render_g y));
      sep := ' ')
    p;
  let x, y = p.(0) in
  Buffer.add_string buf
    (Printf.sprintf " %s,%s'" (render_g x) (render_g y));
  List.iter
    (function
      | Some attr when attr <> "" ->
          Buffer.add_string buf (" " ^ attr)
      | _ -> ())
    attrs;
  Buffer.add_string buf "></polyline>";
  Buffer.contents buf

(* ---- geometry ---- *)

(* signed area; the edge products are float32 in
   sqlite, the sum is double.  Extreme spans can
   overflow the float32 intermediates exactly as
   sqlite's do. *)
let area p =
  let n = Array.length p in
  let acc = ref 0.0 in
  for i = 0 to n - 1 do
    let x0, y0 = p.(i) in
    let x1, y1 = p.((i + 1) mod n) in
    let term =
      f32 (f32 (x0 -. x1) *. f32 (y0 +. y1)) *. 0.5
    in
    acc := !acc +. term
  done;
  !acc

let bbox_coords p =
  let mnx = ref (fst p.(0)) in
  let mxx = ref (fst p.(0)) in
  let mny = ref (snd p.(0)) in
  let mxy = ref (snd p.(0)) in
  Array.iter
    (fun (x, y) ->
      if x < !mnx then mnx := x
      else if x > !mxx then mxx := x;
      if y < !mny then mny := y
      else if y > !mxy then mxy := y)
    p;
  (!mnx, !mxx, !mny, !mxy)

let bbox_of_coords (mnx, mxx, mny, mxy) =
  [| (mnx, mny); (mxx, mny); (mxx, mxy); (mnx, mxy) |]

let bbox p = bbox_of_coords (bbox_coords p)

(* +2 on the segment, +1 beneath it, 0 otherwise;
   the left-most end is not part of the segment *)
let point_beneath_line x0 y0 x1 y1 x2 y2 =
  if x0 = x1 && y0 = y1 then 2
  else if x1 < x2 then
    if x0 <= x1 || x0 > x2 then 0
    else
      let y = y1 +. ((y2 -. y1) *. (x0 -. x1) /. (x2 -. x1)) in
      if y0 = y then 2 else if y0 < y then 1 else 0
  else if x1 > x2 then
    if x0 <= x2 || x0 > x1 then 0
    else
      let y = y1 +. ((y2 -. y1) *. (x0 -. x1) /. (x2 -. x1)) in
      if y0 = y then 2 else if y0 < y then 1 else 0
  else if x0 <> x1 then 0
  else if (y0 < y1 && y0 < y2) || (y0 > y1 && y0 > y2)
  then 0
  else 2

(* 2 inside, 1 on the boundary, 0 outside *)
let contains_point p x0 y0 =
  let n = Array.length p in
  let cnt = ref 0 in
  let v = ref 0 in
  let i = ref 0 in
  while !i < n - 1 && !v <> 2 do
    let x1, y1 = p.(!i) in
    let x2, y2 = p.(!i + 1) in
    v := point_beneath_line x0 y0 x1 y1 x2 y2;
    if !v <> 2 then cnt := !cnt + !v;
    incr i
  done;
  if !v <> 2 then begin
    let x1, y1 = p.(n - 1) in
    let x2, y2 = p.(0) in
    v := point_beneath_line x0 y0 x1 y1 x2 y2
  end;
  if !v = 2 then 1
  else if (!v + !cnt) land 1 = 0 then 0
  else 2

(* Overlap by the same sweep-line classification
   sqlite uses: non-vertical segments of both polygons
   become events at their x ends; sweeping x in
   increasing order, the active segments sorted by y
   (then slope) toggle an inside-mask per polygon, and
   the set of masks seen over nonzero y-intervals
   decides: no mask-3 interval is disjoint (0), only
   mask 3 is identical (4), mask 3+1 is p2 inside p1
   (3), mask 3+2 is p1 inside p2 (2), anything else
   with mask 3 is partial overlap (1).  Active
   segments of different polygons crossing between
   event x positions is partial overlap (1) at once.
   Event and segment orderings follow sqlite's merge
   sorts so tie cases classify identically. *)
type segment = {
  seg_c : float;
  seg_b : float;
  seg_y0 : float;
  seg_side : int;
  mutable seg_y : float;
}

type event = {
  ev_x : float;
  ev_remove : bool;
  ev_seg : segment;
}

(* sqlite's event merge: the right list wins ties *)
let rec merge_events left right =
  match (left, right) with
  | [], _ -> right
  | _, [] -> left
  | l :: ls, r :: rs ->
      if r.ev_x <= l.ev_x then r :: merge_events left rs
      else l :: merge_events ls right

(* sqlite's binary-counter event sort *)
let sort_events events =
  let slots = Array.make 50 [] in
  let mx = ref 0 in
  List.iter
    (fun ev ->
      let p = ref [ ev ] in
      let j = ref 0 in
      while !j < !mx && slots.(!j) <> [] do
        p := merge_events slots.(!j) !p;
        slots.(!j) <- [];
        incr j
      done;
      slots.(!j) <- !p;
      if !j >= !mx then mx := !j + 1)
    events;
  let result = ref [] in
  for i = 0 to !mx - 1 do
    result := merge_events !result slots.(i)
  done;
  !result

(* sqlite's segment merge: by y, then slope; the left
   list wins ties *)
let rec merge_segments left right =
  match (left, right) with
  | [], _ -> right
  | _, [] -> left
  | l :: ls, r :: rs ->
      let d = r.seg_y -. l.seg_y in
      let d = if d = 0.0 then r.seg_c -. l.seg_c else d in
      if d < 0.0 then r :: merge_segments left rs
      else l :: merge_segments ls right

let sort_segments segments =
  let slots = Array.make 50 [] in
  let mx = ref 0 in
  List.iter
    (fun seg ->
      let p = ref [ seg ] in
      let i = ref 0 in
      while !i < !mx && slots.(!i) <> [] do
        p := merge_segments slots.(!i) !p;
        slots.(!i) <- [];
        incr i
      done;
      slots.(!i) <- !p;
      if !i >= !mx then mx := !i + 1)
    segments;
  let result = ref [] in
  for i = 0 to !mx - 1 do
    result := merge_segments !result slots.(i)
  done;
  !result

let overlap p1 p2 =
  let events = ref [] in
  let add_segments p side =
    let n = Array.length p in
    for i = 0 to n - 1 do
      let x0, y0 = p.(i) in
      let x1, y1 = p.((i + 1) mod n) in
      if x0 <> x1 then begin
        let (x0, y0, x1, y1) =
          if x0 > x1 then (x1, y1, x0, y0)
          else (x0, y0, x1, y1)
        in
        (* slope in float32, intercept in double *)
        let c = f32 (f32 (y1 -. y0) /. f32 (x1 -. x0)) in
        let seg =
          { seg_c = c;
            seg_b = y1 -. (x1 *. c);
            seg_y0 = y0;
            seg_side = side;
            seg_y = y0 }
        in
        events :=
          { ev_x = x1; ev_remove = true; ev_seg = seg }
          :: { ev_x = x0; ev_remove = false; ev_seg = seg }
          :: !events
      end
    done
  in
  add_segments p1 1;
  add_segments p2 2;
  (* sqlite appends segment events in polygon order;
     the list above is reversed per segment pair, so
     restore insertion order before sorting *)
  let events = sort_events (List.rev !events) in
  let a_overlap = Array.make 4 false in
  let active = ref [] in
  let need_sort = ref false in
  let crossing = ref false in
  let r_x =
    ref
      (match events with
       | first :: _ when first.ev_x = 0.0 -> -1.0
       | _ -> 0.0)
  in
  let rec sweep = function
    | [] -> ()
    | ev :: rest ->
        if ev.ev_x <> !r_x && not !crossing then begin
          r_x := ev.ev_x;
          if !need_sort then begin
            active := sort_segments !active;
            need_sort := false
          end;
          (* masks over the y-intervals at the
             previous x, then advance segment y to
             this x and check for crossings *)
          let mask = ref 0 in
          let prev = ref None in
          List.iter
            (fun seg ->
              (match !prev with
               | Some p when p.seg_y <> seg.seg_y ->
                   a_overlap.(!mask) <- true
               | _ -> ());
              mask := !mask lxor seg.seg_side;
              prev := Some seg)
            !active;
          let mask = ref 0 in
          let prev = ref None in
          List.iter
            (fun seg ->
              seg.seg_y <- (seg.seg_c *. !r_x) +. seg.seg_b;
              (match !prev with
               | Some p ->
                   if p.seg_y > seg.seg_y
                      && p.seg_side <> seg.seg_side
                   then crossing := true
                   else if p.seg_y <> seg.seg_y then
                     a_overlap.(!mask) <- true
               | None -> ());
              mask := !mask lxor seg.seg_side;
              prev := Some seg)
            !active
        end;
        if not !crossing then begin
          if ev.ev_remove then
            active :=
              List.filter (fun seg -> seg != ev.ev_seg)
                !active
          else begin
            ev.ev_seg.seg_y <- ev.ev_seg.seg_y0;
            active := ev.ev_seg :: !active;
            need_sort := true
          end;
          sweep rest
        end
  in
  sweep events;
  if !crossing then 1
  else if not a_overlap.(3) then 0
  else if a_overlap.(1) && not a_overlap.(2) then 3
  else if (not a_overlap.(1)) && a_overlap.(2) then 2
  else if (not a_overlap.(1)) && not a_overlap.(2) then 4
  else 1

(* 1 if p1 is contained in p2, 2 if identical,
   0 otherwise *)
let within p1 p2 =
  match overlap p1 p2 with 2 -> 1 | 4 -> 2 | _ -> 0

let ccw p =
  if area p < 0.0 then begin
    let n = Array.length p in
    Array.init n (fun i ->
        if i = 0 then p.(0) else p.(n - i))
  end
  else p

let xform p (a, b, c, d, e, f) =
  Array.map
    (fun (x0, y0) ->
      ( f32 ((a *. x0) +. (b *. y0) +. e),
        f32 ((c *. x0) +. (d *. y0) +. f) ))
    p

(* sqlite's sine approximation, used by
   geopoly_regular; angles in [-pi/2, 2pi] *)
let pi = 3.1415926535897932385

let rec sine r =
  if r >= 1.5 *. pi then sine (r -. (2.0 *. pi))
  else if r >= 0.5 *. pi then -.sine (r -. pi)
  else
    let r2 = r *. r in
    let r3 = r2 *. r in
    let r5 = r3 *. r2 in
    (0.9996949 *. r) -. (0.1656700 *. r3)
    +. (0.0075134 *. r5)

let regular ~x ~y ~r ~n =
  if n < 3 || r <= 0.0 then None
  else
    let n = min n 1000 in
    Some
      (Array.init n (fun i ->
           let angle =
             2.0 *. pi *. float_of_int i /. float_of_int n
           in
           ( f32 (x -. (r *. sine (angle -. (0.5 *. pi)))),
             f32 (y +. (r *. sine angle)) )))

(* ---- SQL function wrappers (None = NULL) ---- *)

let geopoly_area v =
  match parse_value v with
  | None -> None
  | Some p ->
      let a = area p in
      (* sqlite3_result_double of NaN is NULL *)
      if Float.is_nan a then None else Some a

let geopoly_blob v =
  Option.map to_blob (parse_value v)

let geopoly_json v =
  Option.map to_json (parse_value v)

let geopoly_svg v attrs =
  Option.map (fun p -> to_svg p attrs) (parse_value v)

let geopoly_bbox v =
  Option.map (fun p -> to_blob (bbox p)) (parse_value v)

(* Aggregate: invalid TEXT/other inputs are skipped,
   but an invalid BLOB contributes a zero bounding
   box (sqlite's geopolyBBox reports success with
   zeroed coordinates for a malformed blob).  No
   contributing input at all is NULL. *)
let geopoly_group_bbox values =
  let acc = ref None in
  List.iter
    (fun v ->
      let coords =
        match parse_value v with
        | Some p -> Some (bbox_coords p)
        | None -> (
            match v with
            | Blob _ -> Some (0.0, 0.0, 0.0, 0.0)
            | _ -> None)
      in
      match coords with
      | None -> ()
      | Some (mnx, mxx, mny, mxy) -> (
          match !acc with
          | None -> acc := Some (mnx, mxx, mny, mxy)
          | Some (a, b, c, d) ->
              acc :=
                Some
                  ( min a mnx, max b mxx, min c mny,
                    max d mxy )))
    values;
  Option.map
    (fun coords -> to_blob (bbox_of_coords coords))
    !acc

let geopoly_contains_point v x y =
  Option.map
    (fun p ->
      contains_point p (value_double x) (value_double y))
    (parse_value v)

let geopoly_overlap a b =
  match (parse_value a, parse_value b) with
  | Some p1, Some p2 -> Some (overlap p1 p2)
  | _ -> None

let geopoly_within a b =
  match (parse_value a, parse_value b) with
  | Some p1, Some p2 -> Some (within p1 p2)
  | _ -> None

let geopoly_ccw v =
  Option.map (fun p -> to_blob (ccw p)) (parse_value v)

let geopoly_xform v params =
  match (parse_value v, params) with
  | Some p, [ a; b; c; d; e; f ] ->
      Some
        (to_blob
           (xform p
              ( value_double a, value_double b,
                value_double c, value_double d,
                value_double e, value_double f )))
  | _ -> None

let geopoly_regular x y r n =
  Option.map to_blob
    (regular ~x:(value_double x) ~y:(value_double y)
       ~r:(value_double r) ~n:(value_int n))

(* geopoly_debug: a no-op returning NULL in normal
   builds *)
let geopoly_debug _v = ()
