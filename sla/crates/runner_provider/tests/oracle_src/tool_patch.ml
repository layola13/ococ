(* oracle_src tool_patch.ml  *)
let name = "patch"

let id = "opencode.tool.patch"

let permission_action = "edit"

let codemode_description =
  "Apply multi-file edits inside `*** Begin Patch` ... `*** End Patch`. \
   Start each operation with `*** Add File: <path>` (every content line \
   prefixed with `+`), `*** Delete File: <path>`, or `*** Update File: \
   <path>` (optional `*** Move to: <path>`, then `@@ [context]` hunks \
   with space/`-`/`+` line prefixes)."

(* packages/core/src/tool/patch.txt, verbatim *)

let description =
  "Use the `patch` tool to edit files. Your patch language is a \
   stripped\xe2\x80\x91down, file\xe2\x80\x91oriented diff format designed to be easy to parse \
   and safe to apply. You can think of it as a high\xe2\x80\x91level envelope:\n\n\
   *** Begin Patch\n\
   [ one or more file sections ]\n\
   *** End Patch\n\n\
   Within that envelope, you get a sequence of file operations.\n\
   You MUST include a header to specify the action you are taking.\n\
   Each operation starts with one of three headers:\n\n\
   *** Add File: <path> - create a new file. Every following line is a + \
   line (the initial contents).\n\
   *** Delete File: <path> - remove an existing file. Nothing follows.\n\
   *** Update File: <path> - patch an existing file in place (optionally \
   with a rename).\n\n\
   Example patch:\n\n\
   ```\n\
   *** Begin Patch\n\
   *** Add File: hello.txt\n\
   +Hello world\n\
   *** Update File: src/app.py\n\
   *** Move to: src/main.py\n\
   @@ def greet():\n\
   -print(\"Hi\")\n\
   +print(\"Hello, world!\")\n\
   *** Delete File: obsolete.txt\n\
   *** End Patch\n\
   ```\n\n\
   It is important to remember:\n\n\
   - You must include a header with your intended action (Add/Delete/Update)\n\
   - You must prefix new lines with `+` even when creating a new file\n"

(* packages/core/src/tool/patch-grammar.txt, verbatim *)

let grammar =
  "start: begin_patch hunk+ end_patch\n\
   begin_patch: \"*** Begin Patch\" LF\n\
   end_patch: \"*** End Patch\" LF?\n\n\
   hunk: add_hunk | delete_hunk | update_hunk\n\
   add_hunk: \"*** Add File: \" filename LF add_line+\n\
   delete_hunk: \"*** Delete File: \" filename LF\n\
   update_hunk: \"*** Update File: \" filename LF change_move? change?\n\n\
   filename: /(.+)/\n\
   add_line: \"+\" /(.*)/ LF -> line\n\n\
   change_move: \"*** Move to: \" filename LF\n\
   change: (change_context | change_line)+ eof_line?\n\
   change_context: (\"@@\" | \"@@ \" /(.+)/) LF\n\
   change_line: (\"+\" | \"-\" | \" \") /(.*)/ LF\n\
   eof_line: \"*** End of File\" LF\n\n\
   %import common.LF\n"

(* ---------- small helpers ---------- *)
