let () =
  let c a b = Printf.printf "%d " (Float.compare a b) in
  c Float.nan 1.; c 1. Float.nan; c Float.nan Float.nan;
  c (-.Float.nan) 1.; c (-0.) 0.; c 0. (-0.); c Float.infinity Float.nan;
  Printf.printf "\nmax nan 1=%f max 1 nan=%f min nan 1=%f min 1 nan=%f\n"
    (max Float.nan 1.) (max 1. Float.nan) (min Float.nan 1.) (min 1. Float.nan);
  Printf.printf "max -0 0 bits=%Lx max 0 -0 bits=%Lx min -0 0 bits=%Lx min 0 -0 bits=%Lx\n"
    (Int64.bits_of_float (max (-0.) 0.)) (Int64.bits_of_float (max 0. (-0.)))
    (Int64.bits_of_float (min (-0.) 0.)) (Int64.bits_of_float (min 0. (-0.)))
