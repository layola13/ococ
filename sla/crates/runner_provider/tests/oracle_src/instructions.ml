(* oracle_src instructions.ml  *)
type observed = Observed_value of Json.t | Observed_unavailable | Observed_removed

type 'a observed_input =
  | Input_value of 'a
  | Input_unavailable
  | Input_removed

type instruction_source = {
  source_key : string;
  read : unit -> observed;
  initial : Json.t -> string option;
  changed : Json.t -> Json.t -> string option;
  removed : Json.t -> string option;
}

exception Duplicate_instruction_key of string

exception Instruction_initialization_blocked of string list

exception Empty_instruction_render of string * string

let require_instruction_text key kind text =
  if text = "" then raise (Empty_instruction_render (key, kind)) else text

(* [make_source] closes a typed definition into one source: [encode]
   turns the read value into canonical JSON, [decode] recovers it for
   rendering ([None] skips). *)

let make_source ~key ~encode ~decode ~read ~initial ~changed ?removed () =
  let initial_text value =
    require_instruction_text key "initial" (initial value)
  in
  {
    source_key = key;
    read =
      (fun () ->
        match read () with
        | Input_value value -> Observed_value (encode value)
        | Input_unavailable -> Observed_unavailable
        | Input_removed -> Observed_removed);
    initial =
      (fun value ->
        match decode value with
        | None -> None
        | Some decoded -> Some (initial_text decoded));
    changed =
      (fun previous current ->
        match decode current with
        | None -> None
        | Some after -> (
            match decode previous with
            | None -> Some (initial_text after)
            | Some before -> (
                match changed before after with
                | None -> None
                | Some text ->
                    Some (require_instruction_text key "changed" text))));
    removed =
      (fun previous ->
        match (decode previous, removed) with
        | Some decoded, Some render -> (
            match render decoded with
            | None -> None
            | Some text -> Some (require_instruction_text key "removed" text))
        | _ -> None);
  }

let combine_sources groups =
  let sources = List.concat groups in
  let seen = ref [] in
  List.iter
    (fun source ->
      if List.mem source.source_key !seen then
        raise (Duplicate_instruction_key source.source_key);
      seen := source.source_key :: !seen)
    sources;
  sources

let read_sources sources =
  List.map (fun source -> (source.source_key, source.read ())) sources

(* Canonical JSON: object keys sorted, no whitespace
   (util/canonical-json.ts). *)

let rec canonical_json = function
  | Json.Array items ->
      "[" ^ String.concat "," (List.map canonical_json items) ^ "]"
  | Json.Object fields ->
      let fields =
        List.sort (fun (a, _) (b, _) -> String.compare a b) fields
      in
      "{"
      ^ String.concat ","
          (List.map
             (fun (key, value) ->
               Json.to_string (Json.String key) ^ ":" ^ canonical_json value)
             fields)
      ^ "}"
  | value -> Json.to_string value

let instruction_hash value =
  Provider_bedrock.sha256_hex (canonical_json value)

type admission = {
  delta : (string * [ `Hash of string | `Removed ]) list;
  blobs : (string * Json.t) list;
}

(* [previous] is the stored key -> hash map; [None] is initialization,
   which any unavailable source blocks. A removed source only deltas
   when it was previously stored; an absent source infers nothing. *)

let diff_sources observed previous =
  (match previous with
   | Some _ -> ()
   | None ->
       let blocked =
         List.filter_map
           (fun (key, value) ->
             match value with Observed_unavailable -> Some key | _ -> None)
           observed
       in
       if blocked <> [] then
         raise (Instruction_initialization_blocked blocked));
  let delta = ref [] in
  let blobs = ref [] in
  List.iter
    (fun (key, value) ->
      match value with
      | Observed_unavailable -> ()
      | Observed_removed -> (
          match previous with
          | Some stored when List.mem_assoc key stored ->
              delta := (key, `Removed) :: !delta
          | _ -> ())
      | Observed_value value ->
          let hash = instruction_hash value in
          let unchanged =
            match previous with
            | Some stored -> List.assoc_opt key stored = Some hash
            | None -> false
          in
          if not unchanged then begin
            delta := (key, `Hash hash) :: !delta;
            blobs := (hash, value) :: !blobs
          end)
    observed;
  { delta = List.rev !delta; blobs = List.rev !blobs }

let apply_hash_delta values delta =
  List.fold_left
    (fun acc (key, value) ->
      match value with
      | `Removed -> List.remove_assoc key acc
      | `Hash hash -> (key, hash) :: List.remove_assoc key acc)
    values delta

let render_update_sources sources previous delta =
  List.filter_map
    (fun source ->
      match List.assoc_opt source.source_key delta with
      | None -> None
      | Some None -> (
          match List.assoc_opt source.source_key previous with
          | None -> None
          | Some stored -> source.removed stored)
      | Some (Some current) -> (
          match List.assoc_opt source.source_key previous with
          | Some stored -> source.changed stored current
          | None -> source.initial current))
    sources
  |> String.concat "\n\n"
