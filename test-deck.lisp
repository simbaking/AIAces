(load ".quicklisp/setup.lisp")
(load "server.lisp")

(in-package :aces-game)
(setf *random-state* (make-random-state t))

(dotimes (i 5)
  (let ((deck (init-deck)))
    (format t "Deck ~A First Card: ~A ~A~%" i (card-rank (first deck)) (card-suit (first deck)))))
