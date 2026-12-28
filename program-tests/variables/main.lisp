(defpackage :main
  (:use :cl :maze))

(in-package :main)

(defun shout (text)
  (write-string text)
  (terpri))

(defun walk (n)
  (let ((walked 0))
    (dotimes (i n)
      (move)
      (incf walked))
    walked))

(defvar *steps* 0)
(setf *steps* (walk 2))
(let ((names (list "a" "b")))
  (dolist (name names)
    (shout name)))
(turn-left)
