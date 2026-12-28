(defpackage :main
  (:use :cl :maze))

(in-package :main)

(defun walk (n)
  (dotimes (i n)
    (move))
