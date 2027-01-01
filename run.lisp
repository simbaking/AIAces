(let ((ql-setup (or (probe-file ".quicklisp/setup.lisp")
                    (probe-file "/root/quicklisp/setup.lisp"))))
  (unless ql-setup
    (error "Quicklisp setup.lisp not found"))
  (load ql-setup))
(let ((fasl (probe-file "server.fasl"))
      (src (probe-file "server.lisp")))
  (if (and #+sbcl t #-sbcl nil
           fasl src (>= (file-write-date fasl) (file-write-date src)))
      (load fasl)
      (load "server.lisp")))
(aces-game::start-server)
(loop
  (handler-case
      (let ((form (read *standard-input* nil :eof)))
        (if (eq form :eof)
            (sleep 3600)
            (print (eval form))))
    (error (e)
      (format *error-output* "Error: ~A~%" e)
      (force-output *error-output*))))
