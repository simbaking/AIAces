(load ".quicklisp/setup.lisp")
(ql:quickload :alexandria)

(setf *random-state* (make-random-state t))

(defun test-shuffle ()
  (let ((lst (list 1 2 3 4 5 6 7 8 9 10)))
    (alexandria:shuffle lst)
    (format t "Shuffled list: ~S~%" lst)))

(test-shuffle)
(test-shuffle)
(test-shuffle)
