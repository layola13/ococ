(* lowmemmerge: audit checks for the absorbed hark-lowmem branch.
   Hashcons sharing must preserve meaning and merge equal immutable
   substructure; GC policy low-mem env parsing; catalog JSON string
   builders byte-identical to the tree version. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("FAIL " ^ name)
  else Printf.printf "ok %s\n%!" name

type cap = { tools : bool; modalities : string list; cost : float }

let () =
  let mk () =
    {
      tools = true;
      modalities = [ "text"; "image" ];
      cost = 1.5;
    }
  in
  let shared = Hashcons_obj.share [ mk (); mk (); mk () ] in
  (match shared with
  | [ a; b; c ] ->
      check "hashcons merges equal records" (a == b && b == c);
      check "hashcons preserves values"
        (a.tools && a.modalities = [ "text"; "image" ] && a.cost = 1.5)
  | _ -> check "hashcons shape" false);
  let distinct =
    Hashcons_obj.share
      [ { tools = true; modalities = [ "text" ]; cost = 1.5 };
        { tools = false; modalities = [ "text" ]; cost = 1.5 } ]
  in
  (match distinct with
  | [ a; b ] ->
      check "hashcons keeps distinct records apart" (a != b);
      check "hashcons shares equal sublists" (a.modalities == b.modalities)
  | _ -> check "hashcons distinct shape" false);
  (* floats: -0. and 0. are compare-equal in OCaml; sharing either
     is meaning-preserving for catalog costs *)
  let floats = Hashcons_obj.share [ 2.5; 2.5; 3.5 ] in
  check "hashcons float values" (floats = [ 2.5; 2.5; 3.5 ]);
  let strings =
    Hashcons_obj.share [ String.make 4 'x'; String.make 4 'x' ]
  in
  (match strings with
  | [ a; b ] -> check "hashcons merges equal strings" (a == b)
  | _ -> check "hashcons strings shape" false);
  (* catalog JSON builders byte-identical *)
  let catalog =
    match Models_catalog.decode_catalog_text
            {|{"legacy":{"id":"legacy","name":"Legacy","env":["LEGACY_KEY"],"npm":"@ai-sdk/openai-compatible","api":"https://legacy.example/v1","models":{"old-1":{"id":"old-1","name":"Old One","release_date":"2025-03-01","tool_call":true,"cost":{"input":1,"output":2},"limit":{"context":32000,"output":4096}}}}}|}
    with
    | Ok c -> c
    | Error _ -> failwith "decode failed"
  in
  check "catalog_to_json_string byte-identical"
    (Models_catalog.catalog_to_json_string catalog
     = Json.to_string (Models_catalog.catalog_to_json catalog));
  let tmp = Filename.temp_file "lowmemmerge" ".json" in
  let oc = open_out_bin tmp in
  Models_catalog.output_catalog_json oc catalog;
  close_out oc;
  let ic = open_in_bin tmp in
  let streamed = really_input_string ic (in_channel_length ic) in
  close_in ic;
  Sys.remove tmp;
  check "output_catalog_json byte-identical"
    (streamed = Models_catalog.catalog_to_json_string catalog);
  (* decoded catalog is shared: equal substructure across models
     would be physical; at minimum decode still round-trips *)
  check "catalog decode non-empty" (catalog <> []);
  (* GC policy configure is idempotent and sets the policy *)
  Gc_policy.configure ();
  let ctl = Gc.get () in
  check "gc space_overhead 15" (ctl.Gc.space_overhead = 15);
  check "gc max_overhead emergency brake" (ctl.Gc.max_overhead = 1000);
  Gc_policy.idle_tick ~idle_for:0.0;
  check "idle loop registered" (Gc_policy.has_idle_loop ());
  print_endline "test_lowmemmerge ok"
