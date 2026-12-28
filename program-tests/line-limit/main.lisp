(defpackage :main
  (:use :cl :maze))

(in-package :main)

(let ((total 0))
  (dotimes (i 12000) (incf total))
  (format t "~A~%" total))
(turn-left)
