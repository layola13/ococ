/* Oracle link stub for Shell_select's external uname_field:
   field 0 is the sysname; "Linux" pins platform = Unix,
   matching this host. Other fields are unused by the port. */
#include <caml/mlvalues.h>
#include <caml/alloc.h>

CAMLprim value ocaml_uname_field(value which) {
  (void)which;
  return caml_copy_string("Linux");
}
