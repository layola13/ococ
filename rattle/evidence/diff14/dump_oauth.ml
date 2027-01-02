module O = Oauth_page
let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf
let dump name s = Printf.printf "%s %s\n" name (hex s)
let () =
  dump "light_vars" O.light_vars;
  dump "dark_vars" O.dark_vars;
  dump "styles" O.styles;
  dump "wordmark" O.wordmark;
  dump "icon_check" O.icon_check;
  dump "icon_cross" O.icon_cross;
  dump "icon_dash" O.icon_dash;
  dump "icon_spinner" O.icon_spinner;
  dump "auto_close_script" O.auto_close_script;
  dump "card_template"
    (O.render_card ~status:"@@STATUS@@" ~headline:"@@HEADLINE@@"
       ~message:"@@MESSAGE@@" ~detail:"@@DETAIL@@"
       ~footnote:"@@FOOTNOTE@@" ());
  dump "document_template"
    (O.render_document ~title:"@@TITLE@@" ~body:"@@BODY@@"
       ~script:"@@SCRIPT@@" ());
  dump "bootstrap_template"
    (O.bootstrap_script ~token_path:"@@TOKEN@@"
       ~provider:(Some "@@PROVIDER@@"))
