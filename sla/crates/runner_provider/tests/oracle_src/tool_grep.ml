(* oracle_src tool_grep.ml  *)
let name = "grep"

let id = "opencode.tool.grep"

let description =
  "Search file contents using ripgrep's regular expression syntax or literal text matching. Use it to locate specific code, symbols, or text patterns, and narrow searches with `path` or `include`. Returns matching file paths, line numbers, and line previews."
