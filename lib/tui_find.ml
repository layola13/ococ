(* Lite session find: plain ASCII case-insensitive search over
   user prompts and assistant text. Unicode case folding and
   markdown-shown counting from the full build are not included. *)
type part = { message_id : string; part_id : string; text : string; markdown : bool }
type match_ = { message_id : string; part_id : string; occurrence : int }

let pattern query =
  let text = String.trim query in
  if text = "" then None else Some (String.lowercase_ascii text)

let ranges text needle =
  match needle with
  | None -> []
  | Some needle ->
      let haystack = String.lowercase_ascii text in
      let n = String.length haystack and m = String.length needle in
      if m = 0 || m > n then []
      else
        let rec go i acc =
          if i + m > n then List.rev acc
          else if String.sub haystack i m = needle then go (i + m) ((i, i + m) :: acc)
          else go (i + 1) acc
        in
        go 0 []

let count_in text needle = List.length (ranges text needle)

let parts_of_messages messages =
  List.concat_map
    (fun message ->
      match message with
      | Message.User { base; text; _ } ->
          if text = "" then []
          else [ { message_id = base.id; part_id = "message"; text; markdown = false } ]
      | Message.Compaction { base; status; _ } ->
          let text =
            String.trim
              (match status with
               | Message.Compaction_running { summary } -> summary
               | Message.Compaction_completed { summary; _ } -> summary
               | Message.Compaction_failed { error; _ } ->
                   if error.type_ = "aborted" then "" else error.message)
          in
          if text = "" then []
          else [ { message_id = base.id; part_id = "message"; text; markdown = true } ]
      | Message.Assistant { base; content; _ } ->
          let _, parts =
            List.fold_left
              (fun (ordinal, acc) part ->
                match part with
                | Message.Text { text; _ } ->
                    let text = String.trim text in
                    ( ordinal + 1,
                      if text = "" then acc
                      else
                        { message_id = base.id; part_id = "text:" ^ string_of_int ordinal; text; markdown = true }
                        :: acc )
                | _ -> (ordinal, acc))
              (0, []) content
          in
          List.rev parts
      | _ -> [])
    messages

let matches ?shown messages query =
  let needle = pattern query in
  match needle with
  | None -> []
  | Some _ ->
      List.concat_map
        (fun (part : part) ->
          let count =
            match shown with
            | Some shown -> (
                match shown part with
                | Some count -> max 0 count
                | None -> count_in part.text needle)
            | None -> count_in part.text needle
          in
          List.init count (fun occurrence ->
              { message_id = part.message_id; part_id = part.part_id; occurrence }))
        (parts_of_messages messages)

let same_match a b =
  match (a, b) with
  | Some a, Some b ->
      a.message_id = b.message_id && a.part_id = b.part_id && a.occurrence = b.occurrence
  | _ -> false

let counts matches =
  List.fold_left
    (fun acc (m : match_) ->
      match List.assoc_opt m.message_id acc with
      | Some n ->
          List.map (fun (id, count) -> if id = m.message_id then (id, n + 1) else (id, count)) acc
      | None -> acc @ [ (m.message_id, 1) ])
    [] matches
