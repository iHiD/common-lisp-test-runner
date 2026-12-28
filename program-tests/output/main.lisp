(defpackage :main
  (:use :cl :maze))

(in-package :main)

(defun greet (name)
  (format t "Hello, ~A~%" name)
  (length name))

(format t "Got ~A~%" (greet "Bob"))
(format t "Moving") (move)
(format t " and done")
