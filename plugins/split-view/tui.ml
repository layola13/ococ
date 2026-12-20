(* split-view tui part: /splitview slash command plus tab
   right-click context-menu entries. Each command answers with
   a generic layout request (dispatch_result layout); the host
   owns the pane rendering and session activation. *)

open Plugin_sdk

let layout value =
  Some (Json.Object [ ("split", Json.String value) ])

let direction_of_input = function
  | None -> "toggle"
  | Some input -> (
      match String.trim (String.lowercase_ascii input) with
      | "" -> "toggle"
      | "right" -> "right"
      | "left" -> "left"
      | "up" -> "up"
      | "down" -> "down"
      | "close" -> "close"
      | "focus" -> "focus"
      | "resize+" | "grow" -> "resize-grow"
      | "resize-" | "shrink" -> "resize-shrink"
      | "scroll-up" -> "scroll-up"
      | "scroll-down" -> "scroll-down"
      | "scroll-bottom" | "bottom" -> "scroll-bottom"
      | "toggle" -> "toggle"
      | _ -> "right")

let toast_for = function
  | "close" -> "Split closed (opencode)"
  | "toggle" -> "Split view toggled"
  | "focus" -> "Split: focused other pane"
  | "resize-grow" -> "Split: main pane wider (alt+arrows)"
  | "resize-shrink" -> "Split: main pane narrower (alt+arrows)"
  | "scroll-up" -> "Split: other pane scrolled up"
  | "scroll-down" -> "Split: other pane scrolled down"
  | "scroll-bottom" -> "Split: other pane at bottom"
  | direction -> "Split " ^ direction

let split_command ~key ~title ?slash_name ?context_menu ?(arguments=false) direction =
  {
    (default_tui_command ~key) with
    id = Some key;
    title = Some title;
    description = Some "Split the current session into two panes";
    slash_name;
    slash_arguments = arguments;
    context_menu;
    run =
      (fun input ->
        let value =
          match direction with
          | Some fixed -> fixed
          | None -> direction_of_input input
        in
        Ok [ toast_for value ]);
    run_layout =
      (fun input ->
        let value =
          match direction with
          | Some fixed -> fixed
          | None -> direction_of_input input
        in
        layout value);
  }

let () =
  serve_tui
    {
      id = "split-view.tui";
      commands =
        [
          split_command ~key:"split-view.split" ~title:"Split view"
            ~slash_name:"splitview" ~arguments:true None;
          (* /opencode: switch back to the original single-pane
             opencode layout, any time *)
          split_command ~key:"split-view.opencode"
            ~title:"Back to opencode" ~slash_name:"opencode"
            (Some "close");
          split_command ~key:"split-view.right" ~title:"Split right"
            ~context_menu:"Split right" (Some "right");
          split_command ~key:"split-view.left" ~title:"Split left"
            ~context_menu:"Split left" (Some "left");
          split_command ~key:"split-view.up" ~title:"Split up"
            ~context_menu:"Split up" (Some "up");
          split_command ~key:"split-view.down" ~title:"Split down"
            ~context_menu:"Split down" (Some "down");
          split_command ~key:"split-view.focus"
            ~title:"Focus other pane" ~context_menu:"Focus other pane"
            (Some "focus");
          split_command ~key:"split-view.close" ~title:"Close split"
            ~context_menu:"Close split" (Some "close");
          split_command ~key:"split-view.grow" ~title:"Grow main pane"
            ~context_menu:"Grow main pane" (Some "resize-grow");
          split_command ~key:"split-view.shrink"
            ~title:"Shrink main pane" ~context_menu:"Shrink main pane"
            (Some "resize-shrink");
          split_command ~key:"split-view.scroll-up"
            ~title:"Scroll other pane up"
            ~context_menu:"Scroll other pane up" (Some "scroll-up");
          split_command ~key:"split-view.scroll-down"
            ~title:"Scroll other pane down"
            ~context_menu:"Scroll other pane down" (Some "scroll-down");
        ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts =
        [
          ( "append",
            "sidebar.content",
            "split-view: /splitview right|left|up|down|focus|resize+|resize-|scroll-up, F6 focus, alt+arrows resize, /opencode back" );
        ];
      on_cleanup = (fun () -> ());
    }
