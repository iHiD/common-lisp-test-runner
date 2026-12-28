(defpackage :main
  (:use :cl :maze))

(in-package :main)

(defun inner (x)
  (car x))

(defun outer (y)
  (inner y))

(move)
(outer 5)
