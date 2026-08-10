(load ".quicklisp/setup.lisp")
(load "server.lisp")
(aces-game::start-server)
(loop (sleep 3600))
