/* cxu-savmtool tree-sitter FFI: native runtime + grammars
   compiled into the cxu plugin executables. No wasm, no
   Bun/TS. Exposes parse to OCaml as a compact line encoding
   (depth|field|type|start_line|start_col|end_line|end_col|
   start_byte|end_byte per named node, 1-based lines) which
   savm_treesitter.ml turns back into a tree. */
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

#include <caml/mlvalues.h>
#include <caml/memory.h>
#include <caml/alloc.h>
#include <caml/fail.h>

#include <tree_sitter/api.h>

const TSLanguage *tree_sitter_bash(void);
const TSLanguage *tree_sitter_javascript(void);
const TSLanguage *tree_sitter_typescript(void);
const TSLanguage *tree_sitter_tsx(void);
const TSLanguage *tree_sitter_python(void);
const TSLanguage *tree_sitter_rust(void);
const TSLanguage *tree_sitter_go(void);
const TSLanguage *tree_sitter_json(void);
const TSLanguage *tree_sitter_toml(void);
const TSLanguage *tree_sitter_yaml(void);
const TSLanguage *tree_sitter_zig(void);
const TSLanguage *tree_sitter_ocaml(void);
const TSLanguage *tree_sitter_ocaml_interface(void);
const TSLanguage *tree_sitter_c(void);
const TSLanguage *tree_sitter_cpp(void);
const TSLanguage *tree_sitter_java(void);
const TSLanguage *tree_sitter_c_sharp(void);

static const struct {
  const char *name;
  const TSLanguage *(*language)(void);
} grammars[] = {
    {"bash", tree_sitter_bash},
    {"javascript", tree_sitter_javascript},
    {"typescript", tree_sitter_typescript},
    {"tsx", tree_sitter_tsx},
    {"python", tree_sitter_python},
    {"rust", tree_sitter_rust},
    {"go", tree_sitter_go},
    {"json", tree_sitter_json},
    {"toml", tree_sitter_toml},
    {"yaml", tree_sitter_yaml},
    {"zig", tree_sitter_zig},
    {"ocaml", tree_sitter_ocaml},
    {"ocaml_interface", tree_sitter_ocaml_interface},
    {"c", tree_sitter_c},
    {"cpp", tree_sitter_cpp},
    {"java", tree_sitter_java},
    {"c_sharp", tree_sitter_c_sharp},
    {NULL, NULL},
};

CAMLprim value caml_savm_ts_available(value unit) {
  CAMLparam1(unit);
  CAMLlocal2(list, cons);
  list = Val_emptylist;
  int count = 0;
  while (grammars[count].name) count++;
  for (int i = count - 1; i >= 0; i--) {
    cons = caml_alloc(2, 0);
    Store_field(cons, 0, caml_copy_string(grammars[i].name));
    Store_field(cons, 1, list);
    list = cons;
  }
  CAMLreturn(list);
}

struct buffer {
  char *data;
  size_t len;
  size_t cap;
  int nodes;
  int has_error_node;
};

static void buf_append(struct buffer *buf, const char *text, size_t n) {
  if (buf->len + n + 1 > buf->cap) {
    size_t cap = buf->cap ? buf->cap * 2 : 65536;
    while (cap < buf->len + n + 1) cap *= 2;
    buf->data = realloc(buf->data, cap);
    if (!buf->data) caml_failwith("savm tree-sitter: out of memory");
    buf->cap = cap;
  }
  memcpy(buf->data + buf->len, text, n);
  buf->len += n;
  buf->data[buf->len] = '\0';
}

#define SAVM_TS_MAX_NODES 200000

static void emit_node(struct buffer *buf, TSNode node, const char *field,
                      int depth) {
  if (buf->nodes >= SAVM_TS_MAX_NODES) return;
  buf->nodes++;
  TSPoint start = ts_node_start_point(node);
  TSPoint end = ts_node_end_point(node);
  /* missing nodes (inserted by error recovery, e.g. python
     "def broken(:") and ERROR nodes both mark a partial
     parse; surface them under stable type names */
  const char *type = ts_node_is_missing(node) ? "MISSING" : ts_node_type(node);
  if (strcmp(type, "ERROR") == 0 || strcmp(type, "MISSING") == 0)
    buf->has_error_node = 1;
  char line[512];
  int n = snprintf(line, sizeof(line), "%d|%s|%s|%u|%u|%u|%u|%u|%u\n",
                   depth, field ? field : "", type,
                   start.row + 1, start.column + 1, end.row + 1,
                   end.column + 1, ts_node_start_byte(node),
                   ts_node_end_byte(node));
  if (n > 0) buf_append(buf, line, (size_t)n < sizeof(line) ? n : sizeof(line) - 1);
  uint32_t child_count = ts_node_named_child_count(node);
  for (uint32_t i = 0; i < child_count; i++) {
    TSNode child = ts_node_named_child(node, i);
    const char *child_field = ts_node_field_name_for_named_child(node, i);
    emit_node(buf, child, child_field, depth + 1);
    if (buf->nodes >= SAVM_TS_MAX_NODES) return;
  }
}

/* parse(language, source) -> string option (line encoding) */
CAMLprim value caml_savm_ts_parse(value language_value, value source_value) {
  CAMLparam2(language_value, source_value);
  CAMLlocal1(result);
  const char *name = String_val(language_value);
  const TSLanguage *language = NULL;
  for (int i = 0; grammars[i].name; i++) {
    if (strcmp(grammars[i].name, name) == 0) {
      language = grammars[i].language();
      break;
    }
  }
  if (!language) CAMLreturn(Val_none);
  TSParser *parser = ts_parser_new();
  if (!parser) CAMLreturn(Val_none);
  if (!ts_parser_set_language(parser, language)) {
    ts_parser_delete(parser);
    CAMLreturn(Val_none);
  }
  const char *source = String_val(source_value);
  size_t length = caml_string_length(source_value);
  TSTree *tree = ts_parser_parse_string(parser, NULL, source, (uint32_t)length);
  ts_parser_delete(parser);
  if (!tree) CAMLreturn(Val_none);
  struct buffer buf = {NULL, 0, 0, 0, 0};
  TSNode root = ts_tree_root_node(tree);
  emit_node(&buf, root, NULL, 0);
  if (ts_node_has_error(root) && !buf.has_error_node) {
    const char *synthetic = "1||ERROR|1|1|1|1|0|0\n";
    buf_append(&buf, synthetic, strlen(synthetic));
  }
  ts_tree_delete(tree);
  result = caml_alloc(1, 0);
  Store_field(result, 0,
              caml_alloc_initialized_string(buf.len, buf.data ? buf.data : ""));
  free(buf.data);
  CAMLreturn(result);
}
