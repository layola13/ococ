(* Differential oracle for the hashcons_obj crate. Runs the
   original lib/hashcons_obj.ml (extracted verbatim from git
   e5af7620 by the runner) on real Obj values: the 4 PRE rows
   (ae11_s14pre oracle row set) verbatim, then physical-
   sharing coverage mirrored in the SLA harness node model.
   Values are built through maker functions / concat /
   of_string so equal-but-distinct inputs are not already
   shared compiler constants. *)

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"
let phys label a c = line label (b (a == c))

let mk_str parts = String.concat "" parts
let mk_pair a c = (a, c)
let mk_triple a c d = (a, c, d)
let mk_list xs = List.map (fun x -> x) xs
let mk_float s = float_of_string s
let mk_closure n = fun x -> x + n
let mk_obj n = object method x = n end
let mk_lazy n = lazy (n + 1)

type variant = A of int | B of int

let mk_a n = A n
let mk_b n = B n

type record = { rx : int; ry : int }

let mk_record x y = { rx = x; ry = y }

let rec f_even x = if x <= 0 then 0 else g_odd (x - 1)
and g_odd x = if x <= 0 then 1 else f_even (x - 1)

let () =
  (* PRE rows, verbatim cases *)
  let shared = Hashcons_obj.share [ ("a", [ 1; 2 ]); ("a", [ 1; 2 ]) ] in
  line "hashcons_obj.share_eq"
    (b (shared = [ ("a", [ 1; 2 ]); ("a", [ 1; 2 ]) ]));
  line "hashcons_obj.share_physical"
    (match shared with [ x; y ] -> b (x == y) | _ -> "?");
  let sharer = Hashcons_obj.sharer () in
  let s1 = Hashcons_obj.share_with sharer (String.concat "" [ "ab"; "cd" ]) in
  let s2 = Hashcons_obj.share_with sharer (String.concat "" [ "abc"; "d" ]) in
  line "hashcons_obj.sharer_string" (s1 ^ "/" ^ b (s1 == s2));
  line "hashcons_obj.share_int" (string_of_int (Hashcons_obj.share 42));

  (* immediates pass through *)
  line "share_neg_int" (string_of_int (Hashcons_obj.share (-7)));
  line "share_max_int"
    (b (Hashcons_obj.share max_int = max_int));
  line "share_bool" (b (Hashcons_obj.share true));
  line "share_char"
    (String.make 1 (Hashcons_obj.share 'z'));
  line "share_unit" (match Hashcons_obj.share () with () -> "unit");
  line "share_empty_list"
    (match Hashcons_obj.share ([] : int list) with [] -> "[]" | _ -> "?");
  line "share_none"
    (match Hashcons_obj.share (None : int option) with
     | None -> "None"
     | Some _ -> "?");

  (* strings / bytes (string_tag, compare merge) *)
  let str_pair =
    Hashcons_obj.share
      (mk_pair (mk_str [ "ab"; "cd" ]) (mk_str [ "abc"; "d" ]))
  in
  phys "string_merge" (fst str_pair) (snd str_pair);
  line "string_content" (fst str_pair);
  let empty_pair =
    Hashcons_obj.share (mk_pair (mk_str [ ""; "" ]) (mk_str [ "" ]))
  in
  phys "string_empty_merge" (fst empty_pair) (snd empty_pair);
  let nul_pair =
    Hashcons_obj.share
      (mk_pair (mk_str [ "a\000"; "b" ]) (mk_str [ "a"; "\000b" ]))
  in
  phys "string_nul_merge" (fst nul_pair) (snd nul_pair);
  line "string_nul_len" (string_of_int (String.length (fst nul_pair)));
  let distinct_str =
    Hashcons_obj.share (mk_pair (mk_str [ "ab" ]) (mk_str [ "ac" ]))
  in
  phys "string_distinct_no_merge" (fst distinct_str) (snd distinct_str);
  let single_str = mk_str [ "unique"; "-string" ] in
  phys "string_identity_first" (Hashcons_obj.share single_str) single_str;
  let bytes_pair =
    Hashcons_obj.share
      (mk_pair
         (Bytes.of_string (mk_str [ "ab" ]))
         (Bytes.of_string (mk_str [ "a"; "b" ])))
  in
  phys "bytes_merge" (fst bytes_pair) (snd bytes_pair);

  (* floats / float arrays (double_tag / double_array_tag) *)
  let float_pair =
    Hashcons_obj.share (mk_pair (mk_float "1.5") (mk_float "1.50"))
  in
  phys "float_merge" (fst float_pair) (snd float_pair);
  let nan_pair =
    Hashcons_obj.share (mk_pair (mk_float "nan") (mk_float "nan"))
  in
  phys "float_nan_merge" (fst nan_pair) (snd nan_pair);
  let zero_pair =
    Hashcons_obj.share (mk_pair (mk_float "-0.") (mk_float "0."))
  in
  phys "float_negzero_merge" (fst zero_pair) (snd zero_pair);
  let distinct_float =
    Hashcons_obj.share (mk_pair (mk_float "1.5") (mk_float "2.5"))
  in
  phys "float_distinct_no_merge" (fst distinct_float) (snd distinct_float);
  let inf_pair =
    Hashcons_obj.share (mk_pair (mk_float "inf") (mk_float "infinity"))
  in
  phys "float_inf_merge" (fst inf_pair) (snd inf_pair);
  let farr_pair =
    Hashcons_obj.share
      (mk_pair
         (Array.map mk_float [| "1.5"; "2.5" |])
         (Array.map mk_float [| "1.50"; "2.50" |]))
  in
  phys "float_array_merge" (fst farr_pair) (snd farr_pair);
  let farr_nan =
    Hashcons_obj.share
      (mk_pair
         (Array.map mk_float [| "nan"; "-0." |])
         (Array.map mk_float [| "nan"; "0." |]))
  in
  phys "float_array_nan_zero_merge" (fst farr_nan) (snd farr_nan);
  let farr_len =
    Hashcons_obj.share
      (mk_pair
         (Array.map mk_float [| "1.5" |])
         (Array.map mk_float [| "1.5"; "1.5" |]))
  in
  phys "float_array_len_no_merge" (fst farr_len) (snd farr_len);

  (* scanned blocks: tag / size / fields *)
  let tuple_pair =
    Hashcons_obj.share (mk_pair (mk_pair 1 2) (mk_pair 1 2))
  in
  phys "tuple_merge" (fst tuple_pair) (snd tuple_pair);
  let cross =
    Hashcons_obj.share (mk_pair (mk_pair 1 2) (mk_record 1 2))
  in
  phys "record_tuple_cross_merge"
    (Obj.repr (fst cross)) (Obj.repr (snd cross));
  let variant_pair =
    Hashcons_obj.share (mk_pair (mk_a 1) (mk_b 1))
  in
  phys "variant_tag_no_merge" (fst variant_pair) (snd variant_pair);
  let variant_same =
    Hashcons_obj.share (mk_pair (mk_b 3) (mk_b 3))
  in
  phys "variant_same_merge" (fst variant_same) (snd variant_same);
  let size_pair =
    Hashcons_obj.share (mk_pair (mk_pair 1 2) (mk_triple 1 2 3))
  in
  phys "size_no_merge" (Obj.repr (fst size_pair)) (Obj.repr (snd size_pair));
  let field_pair =
    Hashcons_obj.share (mk_pair (mk_pair 1 2) (mk_pair 1 3))
  in
  phys "field_diff_no_merge" (fst field_pair) (snd field_pair);
  let list_pair =
    Hashcons_obj.share (mk_pair (mk_list [ 1; 2; 3 ]) (mk_list [ 1; 2; 3 ]))
  in
  phys "list_merge" (fst list_pair) (snd list_pair);
  phys "list_tail_merge"
    (match fst list_pair with _ :: t -> t | [] -> [])
    (match snd list_pair with _ :: t -> t | [] -> []);
  let option_pair =
    Hashcons_obj.share (mk_pair (Some (mk_str [ "x" ])) (Some (mk_str [ "x" ])))
  in
  phys "option_merge" (fst option_pair) (snd option_pair);
  let nested =
    Hashcons_obj.share
      (mk_pair
         (mk_pair (mk_str [ "a" ]) (mk_list [ 1; 2 ]))
         (mk_pair (mk_str [ "a" ]) (mk_list [ 1; 2 ])))
  in
  phys "nested_merge" (fst nested) (snd nested);
  phys "nested_string_merge" (fst (fst nested)) (fst (snd nested));
  phys "nested_list_merge" (snd (fst nested)) (snd (snd nested));
  let deep_diff =
    Hashcons_obj.share
      (mk_pair
         (mk_pair (mk_str [ "a" ]) (mk_list [ 1; 2 ]))
         (mk_pair (mk_str [ "a" ]) (mk_list [ 1; 3 ])))
  in
  phys "deep_leaf_diff_no_merge" (fst deep_diff) (snd deep_diff);
  phys "deep_leaf_diff_string_still_merge"
    (fst (fst deep_diff)) (fst (snd deep_diff));
  let size0_pair =
    Hashcons_obj.share
      (mk_pair (Obj.new_block 0 0) (Obj.new_block 0 0))
  in
  phys "size0_merge" (fst size0_pair) (snd size0_pair);
  let size0_tag =
    Hashcons_obj.share
      (mk_pair (Obj.new_block 0 0) (Obj.new_block 1 0))
  in
  phys "size0_tag_no_merge" (fst size0_tag) (snd size0_tag);
  let rec chain n leaf =
    if n = 0 then [ leaf ] else n :: chain (n - 1) leaf
  in
  let chain_pair =
    Hashcons_obj.share (mk_pair (chain 100 7) (chain 100 7))
  in
  phys "deep_chain_merge" (fst chain_pair) (snd chain_pair);
  let chain_diff =
    Hashcons_obj.share (mk_pair (chain 100 7) (chain 100 8))
  in
  phys "deep_chain_leaf_no_merge" (fst chain_diff) (snd chain_diff);

  (* passthrough tags: closure / infix / object / lazy /
     forward / abstract / custom *)
  let closure1 = mk_closure 1 in
  phys "closure_identity" (Hashcons_obj.share closure1) closure1;
  let closure_pair =
    Hashcons_obj.share (mk_pair (mk_closure 1) (mk_closure 1))
  in
  phys "closure_no_merge" (fst closure_pair) (snd closure_pair);
  let closure_tuple =
    Hashcons_obj.share
      (mk_pair (mk_pair closure1 1) (mk_pair closure1 1))
  in
  phys "closure_in_tuple_merge" (fst closure_tuple) (snd closure_tuple);
  let closure_tuple_diff =
    Hashcons_obj.share
      (mk_pair (mk_pair (mk_closure 1) 1) (mk_pair (mk_closure 1) 1))
  in
  phys "closure_in_tuple_no_merge"
    (fst closure_tuple_diff) (snd closure_tuple_diff);
  phys "infix_identity" (Hashcons_obj.share g_odd) g_odd;
  line "infix_tag" (string_of_int (Obj.tag (Obj.repr g_odd)));
  let infix_tuple =
    Hashcons_obj.share (mk_pair (mk_pair g_odd 1) (mk_pair g_odd 1))
  in
  phys "infix_in_tuple_merge" (fst infix_tuple) (snd infix_tuple);
  let obj1 = mk_obj 1 in
  phys "object_identity" (Hashcons_obj.share obj1) obj1;
  let obj_pair = Hashcons_obj.share (mk_pair (mk_obj 1) (mk_obj 1)) in
  phys "object_no_merge" (fst obj_pair) (snd obj_pair);
  let lazy1 = mk_lazy 1 in
  phys "lazy_identity" (Hashcons_obj.share lazy1) lazy1;
  let lazy_pair =
    Hashcons_obj.share (mk_pair (mk_lazy 1) (mk_lazy 1))
  in
  phys "lazy_no_merge" (fst lazy_pair) (snd lazy_pair);
  let lazy_tuple =
    Hashcons_obj.share (mk_pair (mk_pair lazy1 1) (mk_pair lazy1 1))
  in
  phys "lazy_in_tuple_merge" (fst lazy_tuple) (snd lazy_tuple);
  let forward1 = mk_lazy 5 in
  ignore (Lazy.force forward1);
  line "forward_tag" (string_of_int (Obj.tag (Obj.repr forward1)));
  phys "forward_identity" (Hashcons_obj.share forward1) forward1;
  let forward2 = mk_lazy 5 in
  ignore (Lazy.force forward2);
  let forward_pair =
    Hashcons_obj.share (mk_pair forward1 forward2)
  in
  phys "forward_no_merge" (fst forward_pair) (snd forward_pair);
  let abstract1 =
    let o = Obj.new_block Obj.abstract_tag 1 in
    Obj.set_field o 0 (Obj.repr 42);
    o
  in
  phys "abstract_identity" (Hashcons_obj.share abstract1) abstract1;
  let abstract_pair =
    Hashcons_obj.share
      (mk_pair
         (let o = Obj.new_block Obj.abstract_tag 1 in
          Obj.set_field o 0 (Obj.repr 42);
          o)
         (let o = Obj.new_block Obj.abstract_tag 1 in
          Obj.set_field o 0 (Obj.repr 42);
          o))
  in
  phys "abstract_no_merge" (fst abstract_pair) (snd abstract_pair);
  let custom1 = Int64.of_string "1234567890123" in
  phys "custom_identity" (Hashcons_obj.share custom1) custom1;
  let custom_pair =
    Hashcons_obj.share
      (mk_pair (Int64.of_string "1234567890123")
         (Int64.of_string "1234567890123"))
  in
  phys "custom_no_merge" (fst custom_pair) (snd custom_pair);
  line "custom_eq" (b (fst custom_pair = snd custom_pair));
  let custom_tuple =
    Hashcons_obj.share
      (mk_pair
         (mk_pair (Int64.of_string "99") 1)
         (mk_pair (Int64.of_string "99") 1))
  in
  phys "custom_in_tuple_no_merge" (fst custom_tuple) (snd custom_tuple);

  (* sharer table lifetime / share / share_with *)
  let sh = Hashcons_obj.sharer () in
  let t1 = Hashcons_obj.share_with sh (mk_pair (mk_str [ "k" ]) 1) in
  let t2 = Hashcons_obj.share_with sh (mk_pair (mk_str [ "k" ]) 1) in
  phys "sharer_cross_call_merge" t1 t2;
  let sh_other = Hashcons_obj.sharer () in
  let t3 = Hashcons_obj.share_with sh_other (mk_pair (mk_str [ "k" ]) 1) in
  phys "different_sharer_no_merge" t1 t3;
  let t4 = Hashcons_obj.share (mk_pair (mk_str [ "k" ]) 1) in
  phys "share_fresh_no_merge" t1 t4;
  let sh_small = Hashcons_obj.sharer ~size:1 () in
  let u1 = Hashcons_obj.share_with sh_small (mk_str [ "s" ]) in
  let u2 = Hashcons_obj.share_with sh_small (mk_str [ "s" ]) in
  phys "sharer_size_1" u1 u2;
  let sh_zero = Hashcons_obj.sharer ~size:0 () in
  let u3 = Hashcons_obj.share_with sh_zero (mk_str [ "s" ]) in
  let u4 = Hashcons_obj.share_with sh_zero (mk_str [ "s" ]) in
  phys "sharer_size_0" u3 u4;
  let sh_neg = Hashcons_obj.sharer ~size:(-5) () in
  let u5 = Hashcons_obj.share_with sh_neg (mk_str [ "s" ]) in
  let u6 = Hashcons_obj.share_with sh_neg (mk_str [ "s" ]) in
  phys "sharer_size_negative" u5 u6;
  let once = Hashcons_obj.share (mk_pair (mk_str [ "i" ]) (mk_list [ 1 ])) in
  phys "share_idempotent" (Hashcons_obj.share once) once;
  let sh_idem = Hashcons_obj.sharer () in
  let v1 = Hashcons_obj.share_with sh_idem (mk_pair (mk_str [ "i" ]) 2) in
  phys "sharer_reshare_identity"
    (Hashcons_obj.share_with sh_idem v1) v1;

  (* input is never mutated; unchanged first occurrence is
     itself, a changed block is copied *)
  let orig_fst = mk_pair (mk_str [ "a" ]) (mk_list [ 1 ]) in
  let orig = mk_pair orig_fst (mk_pair (mk_str [ "a" ]) (mk_list [ 1 ])) in
  let shared2 = Hashcons_obj.share orig in
  phys "input_children_not_merged" (fst orig) (snd orig);
  phys "shared_children_merged" (fst shared2) (snd shared2);
  phys "unchanged_first_is_itself" (fst shared2) orig_fst;
  phys "changed_outer_is_copy" shared2 orig;
  let tuple_ints = mk_pair 3 4 in
  phys "unchanged_tuple_identity"
    (Hashcons_obj.share tuple_ints) tuple_ints;
  let shared_str = Hashcons_obj.share (mk_str [ "pre"; "shared" ]) in
  let with_shared =
    Hashcons_obj.share (mk_pair shared_str (mk_str [ "pre"; "shared" ]))
  in
  phys "preshared_child_merge" (fst with_shared) (snd with_shared);

  (* catalog-like repetition *)
  let catalog =
    Hashcons_obj.share
      (mk_list
         [
           mk_record 1 2;
           mk_record 1 2;
           mk_record 1 2;
           mk_record 3 4;
         ])
  in
  (match catalog with
   | [ a; c; d; e ] ->
       line "catalog_repeats"
         (b (a == c) ^ b (c == d) ^ b (a == e) ^ b (catalog = [ a; c; d; e ]))
   | _ -> line "catalog_repeats" "?")
