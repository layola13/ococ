open Plugin_sdk

let () =
  serve_tui
    {
      id = "example.ocaml.tui";
      commands =
        [
          {
            (default_tui_command ~key:"example.hello") with
            id = Some "example.hello";
            title = Some "Hello";
            description = None;
            slash_name = Some "hello";
            run =
              (fun input ->
                Ok [ "ran:" ^ Option.value input ~default:"" ]);
          };
        ];
      toasts = [ "hello from ocaml plugin" ];
      slots = [ "append:sidebar.content" ];
      slot_texts = [];
      on_cleanup = (fun () -> ());
    }
