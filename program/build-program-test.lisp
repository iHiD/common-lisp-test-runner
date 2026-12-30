(load (if (probe-file "program.fasl") "program.fasl" "program.lisp"))
(program:build)
