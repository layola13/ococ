(* OCaml side of the native tree-sitter FFI
   (savm_treesitter_stubs.c). When the build could not fetch
   the pinned grammar sources it links a fallback stub whose
   [available] is empty and [parse] is always None; callers
   then use the lexer fallback and label engine accordingly
   instead of pretending to have an AST. *)

type node = {
  kind : string;
  field : string option;
  start_line : int;
  start_col : int;
  end_line : int;
  end_col : int;
  start_byte : int;
  end_byte : int;
  children : node list;
}

external available : unit -> string list = "caml_savm_ts_available"

external parse_encoded : string -> string -> string option
  = "caml_savm_ts_parse"

let parse language source =
  match parse_encoded language source with
  | None -> None
  | Some encoded ->
      let rows =
        String.split_on_char '\n' encoded
        |> List.filter (fun line -> line <> "")
        |> List.map (fun line ->
               match String.split_on_char '|' line with
               | [ depth; field; kind; sl; sc; el; ec; sb; eb ] ->
                   ( int_of_string depth,
                     {
                       kind;
                       field = (if field = "" then None else Some field);
                       start_line = int_of_string sl;
                       start_col = int_of_string sc;
                       end_line = int_of_string el;
                       end_col = int_of_string ec;
                       start_byte = int_of_string sb;
                       end_byte = int_of_string eb;
                       children = [];
                     } )
               | _ -> failwith "savm tree-sitter: bad node encoding")
      in
      (* rebuild the tree from the depth-first encoding *)
      let rec build depth = function
        | [] -> ([], [])
        | (d, node) :: rest when d = depth ->
            let children, rest = build (depth + 1) rest in
            let siblings, rest = build depth rest in
            ({ node with children } :: siblings, rest)
        | rows -> ([], rows)
      in
      (match build 0 rows with
       | [ root ], _ -> Some root
       | _ -> None)

let text_of source node =
  let length = String.length source in
  let start = max 0 (min node.start_byte length) in
  let stop = max start (min node.end_byte length) in
  String.sub source start (stop - start)
