// Shared Monaco language detection for every cxu-web code surface
// (Explorer editor, right-inspector files, settings files). Previously
// each surface carried its own ~15-extension copy and everything else
// fell back to plaintext with no highlighting.
//
// Ids are Monaco 0.55 language ids, verified against the bundled
// monaco-editor package (esm/vs/basic-languages/*.contribution.js and
// esm/vs/language/*). Monaco ships no ocaml/haskell/erlang/toml/vue/
// svelte/cmake/makefile/diff tokenizer:
//   - .ml/.mli map to "fsharp" (Monaco itself registers .ml/.mli under
//     the F# contribution; it is the closest bundled ML tokenizer);
//   - .vue/.svelte/.astro map to "html";
//   - toml/diff/makefile/cmake/haskell/erlang are registered as small
//     Monarch tokenizers in monacoSupport.ts (loaded with Monaco).
// This module must not import monaco-editor: the file panels import it
// eagerly while Monaco itself stays lazy.

const BY_FILENAME: Record<string, string> = {
  dockerfile: "dockerfile",
  containerfile: "dockerfile",
  makefile: "makefile",
  gnumakefile: "makefile",
  "cmakelists.txt": "cmake",
  gemfile: "ruby",
  rakefile: "ruby",
  podfile: "ruby",
  brewfile: "ruby",
  vagrantfile: "ruby",
  "cargo.lock": "toml",
  "poetry.lock": "toml",
  "go.mod": "ini",
  ".gitignore": "ini",
  ".dockerignore": "ini",
  ".npmignore": "ini",
  ".gitmodules": "ini",
  ".gitconfig": "ini",
  ".gitattributes": "ini",
  ".editorconfig": "ini",
  ".npmrc": "ini",
  ".envrc": "shell",
  ".bashrc": "shell",
  ".zshrc": "shell",
  ".profile": "shell"
};

const BY_EXTENSION: Record<string, string> = {
  // TypeScript / JavaScript
  ts: "typescript", tsx: "typescript", mts: "typescript", cts: "typescript",
  js: "javascript", jsx: "javascript", mjs: "javascript", cjs: "javascript",
  coffee: "coffeescript",
  // Web
  html: "html", htm: "html", xhtml: "html", shtml: "html", jsp: "html",
  asp: "html", aspx: "html", vue: "html", svelte: "html", astro: "html",
  hbs: "handlebars", handlebars: "handlebars", twig: "twig",
  pug: "pug", jade: "pug", cshtml: "razor", liquid: "liquid",
  css: "css", scss: "scss", sass: "scss", less: "less",
  // Data / config
  json: "json", jsonc: "json", json5: "json", jsonl: "json",
  yaml: "yaml", yml: "yaml", toml: "toml",
  ini: "ini", properties: "ini", conf: "ini", cfg: "ini", env: "ini",
  xml: "xml", xsd: "xml", dtd: "xml", svg: "xml", xsl: "xml", xslt: "xml",
  csproj: "xml", props: "xml", targets: "xml", config: "xml", xaml: "xml",
  plist: "xml",
  md: "markdown", markdown: "markdown", mdx: "mdx", rst: "restructuredtext",
  sql: "sql", proto: "proto", graphql: "graphql", gql: "graphql",
  tf: "hcl", tfvars: "hcl", hcl: "hcl",
  dockerfile: "dockerfile", containerfile: "dockerfile",
  diff: "diff", patch: "diff",
  cmake: "cmake", mk: "makefile",
  // Systems
  c: "c", h: "c",
  cpp: "cpp", cc: "cpp", cxx: "cpp", "c++": "cpp",
  hpp: "cpp", hh: "cpp", hxx: "cpp", "h++": "cpp",
  cu: "cpp", cuh: "cpp",
  m: "objective-c", mm: "objective-c",
  rs: "rust", rlib: "rust", go: "go", swift: "swift",
  zig: "plaintext", v: "verilog", sv: "systemverilog", svh: "systemverilog",
  wgsl: "wgsl", s: "mips",
  // JVM / .NET
  java: "java", jav: "java", groovy: "java", gradle: "java",
  kt: "kotlin", kts: "kotlin",
  scala: "scala", sc: "scala", sbt: "scala",
  cs: "csharp", csx: "csharp", fs: "fsharp", fsi: "fsharp", fsx: "fsharp",
  vb: "vb",
  // ML family (Monaco registers .ml/.mli under fsharp)
  ml: "fsharp", mli: "fsharp", re: "fsharp", rei: "fsharp",
  hs: "haskell", lhs: "haskell",
  erl: "erlang", hrl: "erlang",
  ex: "elixir", exs: "elixir",
  clj: "clojure", cljs: "clojure", cljc: "clojure", edn: "clojure",
  scm: "scheme", rkt: "scheme",
  // Scripting
  py: "python", pyw: "python", pyi: "python",
  rb: "ruby", rake: "ruby", gemspec: "ruby",
  php: "php", php4: "php", php5: "php", phtml: "php",
  pl: "perl", pm: "perl", lua: "lua", r: "r", jl: "julia",
  sh: "shell", bash: "shell", zsh: "shell", fish: "shell",
  ps1: "powershell", psm1: "powershell", psd1: "powershell",
  bat: "bat", cmd: "bat",
  dart: "dart", sol: "sol", pas: "pascal", tcl: "tcl",
  tsp: "typespec", bicep: "bicep", qs: "qsharp"
};

export function languageForPath(path: string): string {
  const name = path.split(/[\\/]/).pop()?.toLowerCase() ?? "";
  if (!name) return "plaintext";
  const byName = BY_FILENAME[name];
  if (byName) return byName;
  // Dockerfile.dev / Makefile.am style names.
  if (name.startsWith("dockerfile.") || name.startsWith("containerfile.")) return "dockerfile";
  if (name.startsWith("makefile.")) return "makefile";
  if (name === ".env" || name.startsWith(".env.")) return "ini";
  const dot = name.lastIndexOf(".");
  if (dot <= 0) return "plaintext";
  return BY_EXTENSION[name.slice(dot + 1)] ?? "plaintext";
}

// Monarch definitions for languages Monaco does not bundle. Kept in
// this pure module so scripts/check-monaco-language.ts can compile
// them with Monaco's own Monarch compiler without loading the editor.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export const EXTRA_MONACO_LANGUAGES: Record<string, any> = {
  toml: {
    defaultToken: "",
    tokenizer: {
      root: [
        [/#.*$/, "comment"],
        [/^\s*\[{1,2}[^\]]*\]{1,2}/, "type.identifier"],
        [/^\s*[A-Za-z0-9_.-]+(?=\s*=)/, "variable"],
        [/"""|'''/, { token: "string", next: "@mlstring" }],
        [/"([^"\\]|\\.)*"?/, "string"],
        [/'[^']*'?/, "string"],
        [/\b(true|false)\b/, "keyword"],
        [/\b\d{4}-\d{2}-\d{2}([Tt ]\d{2}:\d{2}(:\d{2})?(\.\d+)?([Zz]|[+-]\d{2}:\d{2})?)?\b/, "number"],
        [/[+-]?(\d[\d_]*(\.\d[\d_]*)?([eE][+-]?\d+)?|0x[0-9a-fA-F_]+|inf|nan)\b/, "number"],
        [/[=[\]{},.]/, "delimiter"]
      ],
      mlstring: [
        [/[^"']+/, "string"],
        [/"""|'''/, { token: "string", next: "@pop" }],
        [/["']/, "string"]
      ]
    }
  },
  diff: {
    defaultToken: "",
    tokenizer: {
      root: [
        [/^(diff|index|---|\+\+\+|rename|similarity|new file|deleted file|old mode|new mode).*$/, "keyword"],
        [/^@@.*@@.*$/, "type.identifier"],
        [/^\+.*$/, "string"],
        [/^-.*$/, "invalid"],
        [/^\\.*$/, "comment"]
      ]
    }
  },
  makefile: {
    defaultToken: "",
    tokenizer: {
      root: [
        [/#.*$/, "comment"],
        [/^\t.*$/, ""],
        [/^[A-Za-z0-9_.-]+(?=\s*[:+?]?=)/, "variable"],
        [/^[^\s:=#][^:=#]*(?=:)/, "type.identifier"],
        [/\$\([^)]*\)|\$\{[^}]*\}|\$[@<^+?*%]/, "variable.predefined"],
        [/\b(if|else|endif|ifeq|ifneq|ifdef|ifndef|include|export|unexport|define|endef|foreach|call|shell|wildcard|patsubst|subst|filter|sort|error|warning|info)\b/, "keyword"],
        [/"([^"\\]|\\.)*"?/, "string"],
        [/'[^']*'?/, "string"]
      ]
    }
  },
  cmake: {
    defaultToken: "",
    tokenizer: {
      root: [
        [/#.*$/, "comment"],
        [/\b(if|elseif|else|endif|foreach|endforeach|while|endwhile|function|endfunction|macro|endmacro|return|break|continue)\b/i, "keyword"],
        [/^\s*[A-Za-z_][A-Za-z0-9_]*(?=\s*\()/, "type.identifier"],
        [/\$\{[^}]*\}/, "variable.predefined"],
        [/"([^"\\]|\\.)*"?/, "string"],
        [/\b(ON|OFF|TRUE|FALSE|YES|NO|NOT|AND|OR|STREQUAL|EQUAL|EXISTS|DEFINED)\b/, "keyword"],
        [/\b\d+(\.\d+)*\b/, "number"]
      ]
    }
  },
  haskell: {
    defaultToken: "",
    keywords: [
      "case", "class", "data", "default", "deriving", "do", "else", "foreign",
      "if", "import", "in", "infix", "infixl", "infixr", "instance", "let",
      "module", "newtype", "of", "qualified", "then", "type", "where", "as",
      "hiding", "forall", "mdo", "proc", "rec"
    ],
    tokenizer: {
      root: [
        [/--.*$/, "comment"],
        [/\{-/, { token: "comment", next: "@blockComment" }],
        [/[A-Z][A-Za-z0-9_']*/, "type.identifier"],
        [/[a-z_][A-Za-z0-9_']*/, { cases: { "@keywords": "keyword", "@default": "variable" } }],
        [/"([^"\\]|\\.)*"?/, "string"],
        [/'(\\.|[^'\\])'/, "string"],
        [/\b\d+(\.\d+)?([eE][+-]?\d+)?\b/, "number"],
        [/::|->|=>|<-|[=|]/, "keyword"]
      ],
      blockComment: [
        [/[^-}]+/, "comment"],
        [/\{-/, { token: "comment", next: "@blockComment" }],
        [/-\}/, { token: "comment", next: "@pop" }],
        [/[-}]/, "comment"]
      ]
    }
  },
  erlang: {
    defaultToken: "",
    keywords: [
      "after", "and", "andalso", "band", "begin", "bnot", "bor", "bsl", "bsr",
      "bxor", "case", "catch", "cond", "div", "end", "fun", "if", "let", "not",
      "of", "or", "orelse", "query", "receive", "rem", "try", "when", "xor",
      "maybe", "else"
    ],
    tokenizer: {
      root: [
        [/%.*$/, "comment"],
        [/^-[a-z_]+\b/, "keyword"],
        [/\?[A-Z_a-z][A-Za-z0-9_]*/, "variable.predefined"],
        [/\b[A-Z_][A-Za-z0-9_@]*/, "variable"],
        [/[a-z][A-Za-z0-9_@]*/, { cases: { "@keywords": "keyword", "@default": "" } }],
        [/"([^"\\]|\\.)*"?/, "string"],
        [/'([^'\\]|\\.)*'?/, "string"],
        [/\$\S/, "string"],
        [/\b\d+#[0-9a-zA-Z]+\b/, "number"],
        [/\b\d+(\.\d+)?([eE][+-]?\d+)?\b/, "number"],
        [/->|=>|:=|\|\||[=<>]/, "keyword"]
      ]
    }
  }
};
