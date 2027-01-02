type info = { id : string; mutable title : string; command : string;
  args : string list; cwd : string; mutable status : string; pid : int;
  mutable exit_code : int option }
