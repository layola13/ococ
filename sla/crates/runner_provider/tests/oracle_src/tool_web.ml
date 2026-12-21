(* oracle_src tool_web.ml  *)
module Webfetch = struct
  let name = "webfetch"
  let id = "opencode.tool.webfetch"
  let max_timeout_seconds = 120.
  let description =
    "Fetch content from an HTTP or HTTPS URL and return it as text, \
     markdown, or HTML. Markdown is the default.\n\n\
     Use a more targeted tool when one is available. This tool is \
     read-only. Large text results may be replaced with a preview while \
     the complete output is retained in managed storage."
  let url_parameter = "The HTTP or HTTPS URL to fetch content from"
  let format_parameter =
    "The format to return the content in. Defaults to markdown."
  let timeout_parameter =
    Printf.sprintf "Optional timeout in seconds (maximum: %d)"
      (int_of_float max_timeout_seconds)
end

module Websearch = struct
  let name = "websearch"
  let id = "opencode.tool.websearch"
  let description ?year () =
    let year =
      match year with
      | Some year -> year
      | None -> (Unix.localtime (Unix.time ())).Unix.tm_year + 1900
    in
    Printf.sprintf
      "Search the web using the user's selected search integration. Use \
       this for current information beyond knowledge cutoff.\n\n\
       The current year is %d. Use this year when searching for recent \
       information or current events."
      year
  let query_parameter = "Websearch query"
end
