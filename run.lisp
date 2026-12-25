(load ".quicklisp/setup.lisp")
(load "server.lisp")
(aces-game::start-server)
(loop
  (handler-case
      (let ((form (read *standard-input* nil :eof)))
        (if (eq form :eof)
            (sleep 3600)
            (print (eval form))))
    (error (e) (format t "Error: ~A~%" e))))

