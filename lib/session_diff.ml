(* core/src/session/diff.ts SessionDiff.turn, shared by the
   session.diff endpoint and the TUI diff viewer's "Last turn"
   source (diffs/load.rs fetches session.diff with context 12).

   A turn runs from the first prompt after the session was last
   idle until the next idle marker, so prompts steered in while
   it was busy belong to the same turn; [to_] extends the range
   through the turn containing a later user message. Compares
   the range's first recorded start snapshot with its last
   recorded end snapshot; only a step still running in the
   active session compares against the working copy. A session
   without any idle marker predates them, so its prompts span
   until the next user message. A range spanning a location
   switch is rejected. No user message / no recorded snapshots
   answers []. *)

type error =
  | Message_not_found of string
  | Turn_range of { field : string; message : string }
  | Snapshot_failed

let turn ~history ~active ~snapshot ?from ?to_ ?context () =
  let indexed = List.mapi (fun index message -> (index, message)) history in
  let resolve field id =
    match
      List.find_opt (fun (_, message) -> Message.id message = id) indexed
    with
    | None -> Error (Message_not_found id)
    | Some (_, Message.User _) as found -> Ok found
    | Some _ ->
        Error
          (Turn_range
             {
               field;
               message = Printf.sprintf "Message %s is not a user message" id;
             })
  in
  let anchor_result =
    match from with
    | Some id -> (
        match resolve "from" id with
        | Ok (Some found) -> Ok (Some found)
        | Ok None -> Ok None
        | Error _ as error -> error)
    | None ->
        Ok
          (List.fold_left
             (fun acc ((_, message) as entry) ->
               match message with Message.User _ -> Some entry | _ -> acc)
             None indexed)
  in
  match anchor_result with
  | Error _ as error -> error
  | Ok None -> Ok []
  | Ok (Some ((anchor_index, anchor_message) as anchor)) -> (
      let last_result =
        match to_ with
        | Some id -> resolve "to" id
        | None -> Ok (Some anchor)
      in
      match last_result with
      | Error _ as error -> error
      | Ok None -> Ok []
      | Ok (Some (last_index, last_message)) ->
          if last_index < anchor_index then
            Error
              (Turn_range
                 {
                   field = "to";
                   message =
                     Printf.sprintf "Message %s precedes %s"
                       (Message.id last_message)
                       (Message.id anchor_message);
                 })
          else
            let users =
              List.filter_map
                (fun (index, message) ->
                  match message with
                  | Message.User _ -> Some index
                  | _ -> None)
                indexed
            in
            let markers =
              List.filter_map
                (fun (index, message) ->
                  match message with
                  | Message.Idle _ -> Some index
                  | _ -> None)
                indexed
            in
            let legacy = markers = [] in
            let opened =
              List.fold_left
                (fun acc index -> if index < anchor_index then index else acc)
                (-1) markers
            in
            let start =
              if legacy then anchor_index
              else
                Option.value
                  (List.find_opt (fun index -> index > opened) users)
                  ~default:anchor_index
            in
            let end_ =
              if legacy then
                List.find_opt (fun index -> index > last_index) users
              else List.find_opt (fun index -> index > last_index) markers
            in
            let steps =
              List.filter_map
                (fun (index, message) ->
                  match message with
                  | Message.Assistant assistant
                    when index > start
                         && (match end_ with
                             | None -> true
                             | Some end_ -> index < end_) ->
                      Some
                        ( index,
                          assistant.snapshot,
                          assistant.time_completed )
                  | _ -> None)
                indexed
            in
            (* diff.ts picks by truthiness (steps.find(step =>
               step.start), findLast(step => step.end)), so an
               empty-string snapshot id in stored data counts as
               unrecorded, not as a tree to diff against *)
            let recorded_id = function
              | Some "" | None -> None
              | Some _ as found -> found
            in
            let snapshot_start snapshot =
              recorded_id
                (Option.bind snapshot (fun snapshot -> snapshot.Message.start))
            in
            let snapshot_end snapshot =
              recorded_id
                (Option.bind snapshot (fun snapshot -> snapshot.Message.end_))
            in
            match
              ( steps,
                List.find_map (fun (_, snapshot, _) -> snapshot_start snapshot)
                  steps )
            with
            | [], _ | _, None -> Ok []
            | (first_index, _, _) :: _, Some from ->
                let final_index, _, final_completed =
                  List.hd (List.rev steps)
                in
                let switches =
                  List.filter_map
                    (fun (index, message) ->
                      match message with
                      | Message.LocationSwitched _ -> Some index
                      | _ -> None)
                    indexed
                in
                if
                  List.exists
                    (fun index -> index > first_index && index < final_index)
                    switches
                then
                  Error
                    (Turn_range
                       {
                         field = "to";
                         message = "Turn range spans a location change";
                       })
                else
                  let recorded =
                    List.fold_left
                      (fun acc (_, snapshot, _) ->
                        match snapshot_end snapshot with
                        | Some _ as found -> found
                        | None -> acc)
                      None steps
                  in
                  let running = active && final_completed = None in
                  (match snapshot with
                   | None -> Ok []
                   | Some service ->
                       let to_ =
                         if running then
                           match Lite_stub.Snapshot.capture service with
                           | Some _ as captured -> captured
                           | None -> recorded
                         else recorded
                       in
                       (match to_ with
                        | None -> Ok []
                        | Some to_ -> (
                            match
                              Lite_stub.Snapshot.diff service ~from ~to_
                                ~context:
                                  (Option.value context ~default:1_000_000)
                                ()
                            with
                            | Ok diffs -> Ok diffs
                            | Error _ -> Error Snapshot_failed))))
