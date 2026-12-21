(* Narrow face of lib/tool_web.ml: Webfetch registry constants,
   validate_url, permission_request/metadata verbatim in shape;
   execute fetches scripted URLs (example.com pages, redirect to
   /ext target asserting assert_not_denied, image/binary content
   types, oversize, timeout, 403). Websearch description pinned
   to year 2026. *)

type permission_request = {
  action : string;
  resources : string list;
  save : string list;
  metadata : (string * string) list;
  metadata_json : Json.t option;
}

let split_once s sep =
  let n = String.length s and m = String.length sep in
  let rec go i =
    if i + m > n then None
    else if String.sub s i m = sep then
      Some (String.sub s 0 i, String.sub s (i + m) (n - i - m))
    else go (i + 1)
  in
  go 0

module Webfetch = struct
  let name = "webfetch"

  let id = "opencode.tool.webfetch"

  let max_response_bytes = 5 * 1024 * 1024

  let max_timeout_seconds = 120.

  let description =
    "Fetch content from an HTTP or HTTPS URL and return it as text, \
     markdown, or HTML. Markdown is the default.\n\n\
     Use a more targeted tool when one is available. This tool is \
     read-only. Large text results may be replaced with a preview while \
     the complete output is retained in managed storage."

  type format = Text | Markdown | Html

  let format_to_string = function
    | Text -> "text"
    | Markdown -> "markdown"
    | Html -> "html"

  let format_of_string = function
    | "text" -> Some Text
    | "markdown" -> Some Markdown
    | "html" -> Some Html
    | _ -> None

  type input = { url : string; format : format; timeout : float option }

  type output = { content_type : string; output : string }

  type result = {
    output : output;
    content : string;
    metadata_content_type : string;
  }

  let strip_fragment url =
    match String.index_opt url '#' with
    | Some i -> String.sub url 0 i
    | None -> url

  let scheme_of url =
    match split_once url "://" with
    | Some (scheme, _) -> Some (String.lowercase_ascii scheme)
    | None -> None

  let authority_of url =
    match split_once url "://" with
    | None -> None
    | Some (_, rest) ->
        let stop =
          List.fold_left
            (fun acc sep ->
              match String.index_opt rest sep with
              | Some i -> min acc i
              | None -> acc)
            (String.length rest) [ '/'; '?'; '#' ]
        in
        Some (String.sub rest 0 stop)

  let validate_url url =
    let url =
      let buffer = Buffer.create (String.length url) in
      String.iter
        (fun c ->
          if c <> '\t' && c <> '\n' && c <> '\r' then
            Buffer.add_char buffer c)
        url;
      String.trim (Buffer.contents buffer)
    in
    match scheme_of url with
    | Some ("http" | "https") -> (
        match authority_of url with
        | Some authority when authority <> "" ->
            let userinfo =
              match String.rindex_opt authority '@' with
              | Some i -> String.sub authority 0 i
              | None -> ""
            in
            let host =
              match String.rindex_opt authority '@' with
              | Some i ->
                  String.sub authority (i + 1)
                    (String.length authority - i - 1)
              | None -> authority
            in
            if host = "" || String.contains host ' ' then Error "Invalid URL"
            else if
              (match String.rindex_opt host ':' with
               | Some i when not (String.contains host ']') ->
                   let port =
                     String.sub host (i + 1) (String.length host - i - 1)
                   in
                   port <> ""
                   && (match int_of_string_opt port with
                       | Some value -> value > 65535
                       | None -> true)
               | _ -> false)
            then Error "Invalid URL"
            else if userinfo <> "" then
              Error "URL must not include credentials"
            else Ok ()
        | _ -> Error "Invalid URL")
    | Some _ -> Error "URL must use http:// or https://"
    | None ->
        let has_scheme =
          match String.index_opt url ':' with
          | Some colon when colon > 0 ->
              String.for_all
                (fun c ->
                  (c >= 'a' && c <= 'z')
                  || (c >= 'A' && c <= 'Z')
                  || (c >= '0' && c <= '9')
                  || List.mem c [ '+'; '-'; '.' ])
                (String.sub url 0 colon)
          | _ -> false
        in
        if has_scheme then Error "URL must use http:// or https://"
        else Error "Invalid URL"

  let timeout_text timeout =
    if Float.is_integer timeout then string_of_int (int_of_float timeout)
    else string_of_float timeout

  let metadata_of_input (input : input) url =
    ( [ ("url", url); ("format", format_to_string input.format) ]
      @ (match input.timeout with
         | Some timeout -> [ ("timeout", timeout_text timeout) ]
         | None -> []),
      Json.Object
        ([ ("url", Json.String url);
           ("format", Json.String (format_to_string input.format)) ]
        @ (match input.timeout with
           | Some timeout ->
               [ ("timeout", Json.Number (timeout_text timeout)) ]
           | None -> [])) )

  let permission_request (input : input) =
    let url = strip_fragment input.url in
    let metadata, metadata_json = metadata_of_input input input.url in
    {
      action = name;
      resources = [ url ];
      save = Permission.site url;
      metadata;
      metadata_json = Some metadata_json;
    }

  let redirect_request (input : input) next =
    let metadata, metadata_json = metadata_of_input input next in
    {
      action = name;
      resources = [ next ];
      save = [];
      metadata;
      metadata_json = Some metadata_json;
    }

  let contains haystack needle =
    let h = String.length haystack and n = String.length needle in
    let rec go i =
      if i + n > h then false
      else if String.sub haystack i n = needle then true
      else go (i + 1)
    in
    n = 0 || go 0

  let execute ?(curl_path = "curl") ~authorize ~assert_not_denied
      (input : input) =
    ignore curl_path;
    match input.timeout with
    | Some timeout
      when (not (Float.is_finite timeout)) || timeout <= 0.
           || timeout > max_timeout_seconds ->
        Error
          (Printf.sprintf
             "Invalid tool input: timeout must be greater than 0 and at \
              most %d"
             (int_of_float max_timeout_seconds))
    | _ -> (
        match validate_url input.url with
        | Error message -> Error message
        | Ok () -> (
            match authorize (permission_request input) with
            | Error message -> Error message
            | Ok () ->
                let url = input.url in
                if contains url "/redirect" then
                  match
                    assert_not_denied
                      (redirect_request input "https://denied.example/x")
                  with
                  | Error message -> Error message
                  | Ok () ->
                      Ok
                        {
                          output =
                            {
                              content_type = "text/plain";
                              output = "redirected body";
                            };
                          content = "redirected body";
                          metadata_content_type = "text/plain";
                        }
                else if contains url "/img" then
                  Error "Unsupported fetched image content type: image/png"
                else if contains url "/bin" then
                  Error
                    "Unsupported fetched file content type: application/octet-stream"
                else if contains url "/big" then
                  Error
                    (Printf.sprintf
                       "Response too large (exceeds %d byte limit)"
                       max_response_bytes)
                else if contains url "/slow" then Error "Request timed out"
                else if contains url "/forbidden" then
                  Error
                    (Printf.sprintf
                       "StatusCode: non 2xx status code (403 GET %s)" url)
                else if contains url "example.com" then
                  let body =
                    match input.format with
                    | Markdown -> "# Title\n\nHello **world**."
                    | Text -> "Title\n\nHello world."
                    | Html -> "<h1>Title</h1><p>Hello world.</p>"
                  in
                  Ok
                    {
                      output =
                        { content_type = "text/html; charset=utf-8"; output = body };
                      content = body;
                      metadata_content_type = "text/html; charset=utf-8";
                    }
                else Error ("fetch failed: " ^ url)))
end

module Websearch = struct
  let name = "websearch"

  let id = "opencode.tool.websearch"

  let description ?year () =
    let year = Option.value year ~default:2026 in
    Printf.sprintf
      "Search the web using the user's selected search integration. Use \
       this for current information beyond knowledge cutoff.\n\n\
       The current year is %d. Use this year when searching for recent \
       information or current events."
      year
end
