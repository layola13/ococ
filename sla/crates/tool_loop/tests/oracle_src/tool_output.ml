(* Narrow face of lib/tool_output.ml: truncate with the real
   bounding algorithm; the retained-file name is pinned and the
   write is scripted (directories starting with "/fail" fail with
   "Permission denied"), and byte_boundary stops at code-point
   boundaries (no grapheme segmentation). *)

let max_lines = 2_000

let max_bytes = 50 * 1024

type content = Text of string | File of Json.t

type result = { content : content list; metadata : (string * Json.t) list }

type limits = { mutable max_lines : int; mutable max_bytes : int }

type t = { directory : string; limits : limits }

let create ~data () =
  { directory = data ^ "/tool-output"; limits = { max_lines; max_bytes } }

let with_limits ~max_lines ~max_bytes t =
  t.limits.max_lines <- max_lines;
  t.limits.max_bytes <- max_bytes;
  t

let count_lines text =
  if text = "" then 0
  else
    let count = ref 1 in
    let n = String.length text in
    for i = 0 to n - 2 do
      if text.[i] = '\n' then incr count
    done;
    !count

let after_lines text count =
  let n = String.length text in
  let rec go index line =
    if line >= count then index
    else
      match String.index_from_opt text index '\n' with
      | None -> n
      | Some next -> go (next + 1) (line + 1)
  in
  go 0 0

let byte_boundary text budget =
  let budget = max 0 budget in
  let n = String.length text in
  if budget >= n then n
  else
    let rec boundary i =
      if i <= 0 then 0
      else if Char.code text.[i] land 0xC0 = 0x80 then boundary (i - 1)
      else i
    in
    let index = boundary budget in
    if index = 0 then 0
    else
      let before = Char.code text.[index - 1] in
      let after = Char.code text.[index] in
      if before < 0x80 && after < 0x80 then
        if before = 13 && after = 10 then index - 1 else index
      else index

let file_name () = "tool_00000000000000000"

let truncate t result =
  if List.mem_assoc "truncated" result.metadata then result
  else
    let result =
      {
        result with
        metadata =
          List.filter (fun (key, _) -> key <> "truncated") result.metadata;
      }
    in
    let text =
      List.fold_left
        (fun joined item ->
          match item with
          | File _ -> joined
          | Text text ->
              if joined = "" || joined.[String.length joined - 1] = '\n'
              then joined ^ text
              else joined ^ "\n" ^ text)
        "" result.content
    in
    let limits = t.limits in
    let total_lines = count_lines text in
    if total_lines <= limits.max_lines && String.length text <= limits.max_bytes
    then
      {
        result with
        metadata = result.metadata @ [ ("truncated", Json.Bool false) ];
      }
    else
      let end_ =
        min (after_lines text limits.max_lines)
          (byte_boundary text limits.max_bytes)
      in
      let shown =
        let stop =
          if end_ >= 2 && String.sub text (end_ - 2) 2 = "\r\n" then end_ - 2
          else if end_ >= 1 && text.[end_ - 1] = '\n' then end_ - 1
          else end_
        in
        String.sub text 0 stop
      in
      let file = t.directory ^ "/" ^ file_name () in
      let failure =
        if
          String.length t.directory >= 5
          && String.sub t.directory 0 5 = "/fail"
        then Some "Permission denied"
        else None
      in
      let shown_lines = count_lines (String.sub text 0 end_) in
      let last_line_cut =
        shown_lines > 0
        && String.length shown < String.length text
        && text.[String.length shown] <> '\n'
        && not
             (String.length text - String.length shown >= 2
             && String.sub text (String.length shown) 2 = "\r\n")
      in
      let range =
        if shown_lines = 0 then "0 lines"
        else Printf.sprintf "lines 1-%d" shown_lines
      in
      let marker =
        Printf.sprintf "[showing %s of %d%s; %s]" range total_lines
          (if last_line_cut then " (last line cut)" else "")
          (match failure with
          | None -> "full output saved to " ^ file
          | Some message -> "full output could not be saved: " ^ message)
      in
      let remaining = ref (String.length shown) in
      let separator = ref false in
      let marked = ref false in
      let bounded = ref [] in
      List.iter
        (fun item ->
          match item with
          | File _ -> bounded := item :: !bounded
          | Text text ->
              if !separator && !remaining > 0 then decr remaining;
              separator := text <> "" && text.[String.length text - 1] <> '\n';
              if (not !marked) && !remaining >= String.length text then begin
                bounded := item :: !bounded;
                remaining := !remaining - String.length text
              end
              else begin
                if !remaining > 0 then
                  bounded :=
                    Text (String.sub text 0 !remaining) :: !bounded;
                if not !marked then bounded := Text marker :: !bounded;
                remaining := 0;
                marked := true
              end)
        result.content;
      if not !marked then bounded := Text marker :: !bounded;
      {
        content = List.rev !bounded;
        metadata =
          result.metadata
          @ [ ("truncated", Json.Bool true) ]
          @ (match failure with
            | None -> [ ("outputPath", Json.String file) ]
            | Some _ -> []);
      }
