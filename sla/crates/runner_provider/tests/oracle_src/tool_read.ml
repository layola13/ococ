(* oracle_src tool_read.ml  *)
let name = "read"

let id = "opencode.tool.read"

let description =
  String.concat " "
    [
      "Read the contents of a file or directory. Supports text files, images, and PDFs.";
      "Each text line is prefixed by its 1-based line number as <line>: <content>. The prefix is for reference and is not part of the file content. Directory entries are returned one per line.";
      "Use offset and limit to read large files or directories in sections. Prefer one larger read over many small slices, and use grep to find specific content in large files.";
    ]

(* read.ts description(true): catalog/search text under full_codemode. *)

let codemode_description =
  "Read a file or directory: text, images, and PDFs. An image or \
   PDF is attached to the execute result even if the program \
   doesn't return it. A call returns one page, at most 2000 lines \
   or 50 KB, and `next` is where the following page starts. Use \
   `Bun.file` to read files without these limits."
