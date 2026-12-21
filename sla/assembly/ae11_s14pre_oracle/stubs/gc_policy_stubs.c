/* AE11-S14-PRE oracle C stubs for gc_policy's malloc externals.
   The real implementations live in the ococ C runtime; oracle
   rows never call the trim/tune surfaces, so these are inert. */
#include <caml/mlvalues.h>

CAMLprim value ocaml_opencode_malloc_tune(value a, value b) {
  (void)a;
  (void)b;
  return Val_false;
}

CAMLprim value ocaml_opencode_malloc_trim(value unit) {
  (void)unit;
  return Val_false;
}

CAMLprim value ocaml_opencode_trim_file_text(value unit) {
  (void)unit;
  return Val_int(0);
}

CAMLprim value ocaml_opencode_trim_file_data(value unit) {
  (void)unit;
  return Val_int(0);
}
