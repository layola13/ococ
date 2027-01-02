(* Oracle substitute: verbatim extract lib/sqlite_store.ml
   hex_encode (49-55) + sql_text (68); now_ms/exec are
   deterministic capture stubs (oracle: Message.now_ms /
   real sqlite exec, result ignored by prune). *)
let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
type t = unit
let probe_now = ref 0L
let last_exec = ref ""
let exec_count = ref 0
let now_ms () = !probe_now
let exec _store script =
  last_exec := script;
  incr exec_count;
  Ok []
