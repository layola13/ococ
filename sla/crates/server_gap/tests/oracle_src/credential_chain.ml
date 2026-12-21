(* Face for Credential_chain (Stage F): read_file answers from a
   scripted file map (the lib reads the real file and maps every
   failure to None); heap_dump reads /proc/self/status. *)

let scripted_files : (string * string) list ref = ref []

let read_file path = List.assoc_opt path !scripted_files
