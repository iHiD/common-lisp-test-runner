(defpackage :main
  (:use :cl :maze))

(in-package :main)

(defun finish ()
  (turn-left)
  (format t "Finished~%"))

(format t "Starting~%")
(loop while (can-move-p)
      do (move))
(finish)
