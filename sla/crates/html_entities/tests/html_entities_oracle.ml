(* Differential oracle for the html_entities crate. Runs the
   original lib/html_entities.ml (extracted verbatim from git
   e5af7620 by the runner): the PRE rows, then a full-table
   pass (every entry: direct table value and lookup result,
   hex-encoded), sortedness, negative lookups and index
   bounds. Values are hex-encoded on both sides so the
   UTF-8 bytes compare exactly in plain lines. *)

let line label value = Printf.printf "%s=%s\n" label value
let opt = function None -> "-" | Some s -> s

let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let hex_opt = function None -> "-" | Some s -> hex s

let () =
  (* PRE rows, verbatim cases (values hex-encoded) *)
  line "html_entities.lookup"
    (String.concat ","
       (List.map
          (fun name -> name ^ "=" ^ hex_opt (Html_entities.lookup name))
          [ "amp"; "lt"; "gt"; "quot"; "apos"; "nbsp"; "copy"; "hellip";
            "zwj"; "nosuchentity" ]));
  line "html_entities.table_size"
    (string_of_int (Array.length Html_entities.table));
  (* full table: direct value and lookup, every entry *)
  Array.iteri
    (fun i (name, value) ->
      line
        (Printf.sprintf "entry%d" i)
        (name ^ "=" ^ hex value ^ "/"
        ^ hex_opt (Html_entities.lookup name)))
    Html_entities.table;
  (* sortedness of the table as shipped *)
  let sorted = ref true in
  for i = 1 to Array.length Html_entities.table - 1 do
    if fst Html_entities.table.(i - 1) >= fst Html_entities.table.(i)
    then sorted := false
  done;
  line "sorted" (if !sorted then "1" else "0");
  (* negative / boundary lookups *)
  List.iter
    (fun name ->
      line ("neg:" ^ hex name) (hex_opt (Html_entities.lookup name)))
    [ ""; "amp "; " amp"; "Amp"; "aMp"; "ampx"; "am"; "zzzz"; "AEligx";
      "0"; "CounterClockwiseContourIntegra";
      "CounterClockwiseContourIntegralx"; "a;b"; "a=b"; "\xc3\xa9";
      "AMP"; "AElig"; "zwnj"; "zwjx" ];
  (* index bounds via the table itself *)
  line "bounds"
    (fst Html_entities.table.(0) ^ "/"
    ^ fst Html_entities.table.(Array.length Html_entities.table - 1))
