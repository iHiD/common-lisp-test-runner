(defpackage :maze
  (:use :cl)
  (:export
   :move
   :turn-left
   :turn-right
   :can-move-p
   :can-turn-left-p
   :can-turn-right-p))

(in-package :maze)

(interop:define-call move "move" ())
(interop:define-call turn-left "turn_left" ())
(interop:define-call turn-right "turn_right" ())
(interop:define-call can-move-p "can_move" () :boolean)
(interop:define-call can-turn-left-p "can_turn_left" () :boolean)
(interop:define-call can-turn-right-p "can_turn_right" () :boolean)

;; A program that defines its own function with one of these names gets an error.
(sb-ext:lock-package :maze)
