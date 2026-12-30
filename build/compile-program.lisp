(require :asdf)

;;; program.lisp reads symbols from the worlds-trace package, so trace.lisp is
;;; compiled and loaded first.
(dolist (name '("program/trace.lisp" "program/program.lisp"))
  (multiple-value-bind (fasl warnings-p failure-p) (compile-file name)
    (declare (ignore warnings-p))
    (when (or failure-p (null fasl))
      (format *error-output* "~A failed to compile~%" name)
      (sb-ext:exit :code 1))
    (when (search "trace" name)
      (load fasl))))
