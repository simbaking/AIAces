import re

with open("server.lisp", "r") as f:
    text = f.read()

# Replace process-one-cpu-step entirely, and add handle-discard & cpu-resolve-effect right before it
process_cpu_pattern = re.compile(r"\(defun process-one-cpu-step \(\).*?(?=\n\n;;; --- API Endpoints ---)", re.DOTALL)

new_logic = """(defun handle-discard (state p c)
  (let* ((hand (player-hand p))
         (rank (card-rank c))
         (num-players (length (game-players state))))
    (setf (player-hand p) (remove c hand :count 1 :test #'eq))
    (push c (player-discard p))
    (setf (game-message state) (format nil "~A discarded ~A." (player-name p) rank))
    
    (cond
      ((string= rank "THREE")
       (dotimes (i 3)
         (let ((drawn (pop (game-deck state))))
           (when drawn (push drawn (player-hand p)))))
       (setf (game-message state) (format nil "~A discarded 3 and drew 3 cards!" (player-name p)))
       (advance-turn state))
       
      ((string= rank "FIVE")
       (let ((drawn (pop (game-deck state))))
         (when drawn (push drawn (player-hand p))))
       (setf (game-message state) (format nil "~A discarded 5 and drew 1 card!" (player-name p)))
       (advance-turn state))
       
      ((string= rank "FOUR")
       (setf (game-message state) (format nil "~A discarded 4! Skip 2 players!" (player-name p)))
       (if (> num-players 2)
           (advance-turn state 3)
           (advance-turn state 2)))
           
      ((or (string= rank "SIX") (string= rank "NINE"))
       (setf (game-message state) (format nil "~A discarded ~A! Skip 1 player!" (player-name p) rank))
       (advance-turn state 2))
       
      ((string= rank "JACK")
       (setf (game-message state) (format nil "~A discarded Jack! Turn order reversed!" (player-name p)))
       (if (> num-players 2)
           (progn
             (setf (game-turn-dir state) (* -1 (game-turn-dir state)))
             (advance-turn state))
           (advance-turn state 2)))
           
      ((string= rank "SEVEN")
       (setf (game-effect-state state) `((:type . "SEVEN") (:player . ,(player-id p)))))
       
      ((string= rank "EIGHT")
       (setf (game-effect-state state) `((:type . "EIGHT") (:player . ,(player-id p)))))
       
      ((string= rank "TEN")
       (setf (game-effect-state state) `((:type . "TEN") (:player . ,(player-id p)))))
       
      ((string= rank "QUEEN")
       (let ((top3 nil))
         (dotimes (i 3)
           (let ((drawn (pop (game-deck state))))
             (when drawn (push drawn top3))))
         (setf top3 (nreverse top3))
         (setf (game-effect-state state) 
               `((:type . "QUEEN") 
                 (:player . ,(player-id p))
                 (:cards . ,top3)))))
                 
      ((string= rank "JOKER")
       (setf (game-effect-state state) `((:type . "JOKER") (:player . ,(player-id p)))))
       
      (t
       (advance-turn state)))))

(defun cpu-resolve-effect (state p)
  (let* ((effect (game-effect-state state))
         (type (cdr (assoc :type effect)))
         (players (game-players state))
         (target-opp (find-if (lambda (x) (not (string= (player-id x) (player-id p)))) players)))
    (cond
      ((string= type "SEVEN")
       (let ((c (first (player-hand p))))
         (when (and c target-opp)
           (setf (player-hand p) (remove c (player-hand p) :count 1 :test #'eq))
           (push c (player-stack target-opp))
           (setf (game-message state) (format nil "~A used 7 to put ~A on ~A's stack!" (player-name p) (card-rank c) (player-name target-opp))))))
      ((string= type "EIGHT")
       (when target-opp
         (let ((h (player-hand target-opp)))
           (when h
             (let ((c (nth (random (length h)) h)))
               (setf (player-hand target-opp) (remove c h :count 1 :test #'eq))
               (push c (player-hand p))
               (setf (game-message state) (format nil "~A used 8 to steal from ~A!" (player-name p) (player-name target-opp))))))))
      ((string= type "TEN")
       (when target-opp
         (let ((c (pop (player-discard target-opp))))
           (when c
             (push c (player-hand p))
             (setf (game-message state) (format nil "~A used 10 to take from ~A's discard!" (player-name p) (player-name target-opp)))))))
      ((string= type "QUEEN")
       (let ((cards (cdr (assoc :cards effect))))
         (when cards
           (push (first cards) (player-hand p))
           (when (second cards) (push (second cards) (game-deck state)))
           (when (third cards) (push (third cards) (game-deck state)))
           (setf (game-message state) (format nil "~A used Fortune Seer!" (player-name p))))))
      ((string= type "JOKER")
       (let ((c (first (player-discard p))))
         (when c
           (setf (player-discard p) (remove c (player-discard p) :count 1 :test #'eq))
           (push c (player-hand p))
           (setf (game-message state) (format nil "~A used Joker to return a discard to hand." (player-name p)))))))
    (setf (game-effect-state state) nil)
    (advance-turn state)))

(defun process-one-cpu-step ()
  (when (and *game-state* (not (game-over *game-state*)))
    (let* ((idx (game-current-player-idx *game-state*))
           (p (nth idx (game-players *game-state*))))
      (unless (player-is-pc p)
        (let ((effect (game-effect-state *game-state*)))
          (if effect
              (let ((eff-player (cdr (assoc :player effect))))
                (when (string= eff-player (player-id p))
                  (cpu-resolve-effect *game-state* p)))
              (cond
                ((not (player-has-drawn p))
                 (let ((c (pop (game-deck *game-state*))))
                   (when c
                     (push c (player-hand p))
                     (setf (game-message *game-state*) (format nil "~A drew a card." (player-name p)))))
                 (setf (player-has-drawn p) t))
                (t
                 (multiple-value-bind (action card) (get-best-move *game-state* idx)
                   (cond
                     ((eq action :play)
                      (setf (player-hand p) (remove card (player-hand p) :count 1 :test #'eq))
                      (push card (player-stack p))
                      (setf (game-message *game-state*) (format nil "~A played ~A." (player-name p) (card-rank card)))
                      (when (string= (card-rank card) "ACE")
                        (setf (game-over *game-state*) t)
                        (setf (game-message *game-state*) (format nil "~A Wins!" (player-name p)))))
                     ((eq action :discard)
                      (when card
                        (handle-discard *game-state* p card)))
                     ((eq action :skip)
                      (setf (game-message *game-state*) (format nil "~A skipped their turn." (player-name p)))
                      (advance-turn *game-state*))))))))))))"""

text = process_cpu_pattern.sub(new_logic, text)

# Now rewrite api-skip and api-discard
api_skip_pattern = re.compile(r"\(define-easy-handler \(api-skip.*?\(encode-json-to-string '\(\(:status \. \"ok\"\)\)\)\)", re.DOTALL)
new_api_skip = """(define-easy-handler (api-skip :uri "/api/skip") (player)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (setf (game-message *game-state*) (format nil "~A skipped their turn." (player-name p)))
        (advance-turn *game-state*))))
  (encode-json-to-string '((:status . "ok"))))"""
text = api_skip_pattern.sub(new_api_skip, text)

api_discard_pattern = re.compile(r"\(define-easy-handler \(api-discard.*?\(encode-json-to-string '\(\(:status \. \"ok\"\)\)\)\)", re.DOTALL)
new_api_discard = """(define-easy-handler (api-discard :uri "/api/discard") (player cardIdx)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (let* ((idx (parse-integer cardIdx))
               (hand (player-hand p))
               (c (nth idx hand)))
          (handle-discard *game-state* p c)))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-resolve-effect :uri "/api/resolve-effect") ()
  (setf (content-type*) "application/json")
  (when (and *game-state* (game-effect-state *game-state*))
    (let* ((body (raw-post-data :as :string))
           (json (when body (decode-json-from-string body)))
           (player-id (cdr (assoc :player json)))
           (type (cdr (assoc :type (game-effect-state *game-state*))))
           (p (find player-id (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (cond
          ((string= type "SEVEN")
           (let* ((target-id (cdr (assoc :target-id json)))
                  (card-idx (cdr (assoc :card-idx json)))
                  (target-p (find target-id (game-players *game-state*) :key #'player-id :test #'string=))
                  (c (when card-idx (nth card-idx (player-hand p)))))
             (when (and target-p c)
               (setf (player-hand p) (remove c (player-hand p) :count 1 :test #'eq))
               (push c (player-stack target-p))
               (setf (game-message *game-state*) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c))))))
          ((string= type "EIGHT")
           (let* ((target-id (cdr (assoc :target-id json)))
                  (target-p (find target-id (game-players *game-state*) :key #'player-id :test #'string=))
                  (choice (cdr (assoc :choice json))))
             (when target-p
               (cond
                 ((string= choice "HAND")
                  (let ((h (player-hand target-p)))
                    (when h
                      (let ((c (nth (random (length h)) h)))
                        (setf (player-hand target-p) (remove c h :count 1 :test #'eq))
                        (push c (player-hand p))
                        (setf (game-message *game-state*) (format nil "~A stole a card from ~A!" (player-name p) (player-name target-p)))))))
                 ((string= choice "STACK")
                  (let ((c (pop (player-stack target-p))))
                    (when c
                      (push c (player-hand p))
                      (setf (game-message *game-state*) (format nil "~A stole from ~A's stack!" (player-name p) (player-name target-p))))))
                 ((string= choice "DISCARD")
                  (let ((c (pop (player-discard target-p))))
                    (when c
                      (push c (player-hand p))
                      (setf (game-message *game-state*) (format nil "~A stole from ~A's discard!" (player-name p) (player-name target-p))))))))))
          ((string= type "TEN")
           (let* ((target-id (cdr (assoc :target-id json)))
                  (target-p (find target-id (game-players *game-state*) :key #'player-id :test #'string=))
                  (choice (cdr (assoc :choice json))))
             (when target-p
               (cond
                 ((string= choice "STACK")
                  (dotimes (i 3)
                    (let ((c (pop (player-stack target-p))))
                      (when c (push c (player-hand p)))))
                  (setf (game-message *game-state*) (format nil "~A took up to 3 from ~A's stack!" (player-name p) (player-name target-p))))
                 ((string= choice "DISCARD")
                  (let ((c (pop (player-discard target-p))))
                    (when c
                      (push c (player-hand p))
                      (setf (game-message *game-state*) (format nil "~A took 1 from ~A's discard!" (player-name p) (player-name target-p))))))))))
          ((string= type "QUEEN")
           (let* ((keep-idx (cdr (assoc :keep-idx json)))
                  (cards (cdr (assoc :cards (game-effect-state *game-state*))))
                  (kept (nth keep-idx cards))
                  (rest (loop for c in cards for i from 0 when (/= i keep-idx) collect c))
                  (order (cdr (assoc :order json)))
                  (first-back (if (equal order 0) (first rest) (second rest)))
                  (second-back (if (equal order 0) (second rest) (first rest))))
             (push kept (player-hand p))
             (when second-back (push second-back (game-deck *game-state*)))
             (when first-back (push first-back (game-deck *game-state*)))
             (setf (game-message *game-state*) (format nil "~A used Fortune Seer!" (player-name p)))))
          ((string= type "JOKER")
           (let* ((choice (cdr (assoc :choice json)))
                  (card-idx-1 (cdr (assoc :card-idx-1 json)))
                  (card-idx-2 (cdr (assoc :card-idx-2 json))))
             (cond
               ((string= choice "HAND")
                (let* ((d (player-discard p))
                       (c (when card-idx-1 (nth card-idx-1 d))))
                  (when c
                    (setf (player-discard p) (remove c d :count 1 :test #'eq))
                    (push c (player-hand p))
                    (setf (game-message *game-state*) (format nil "~A returned a discard to hand." (player-name p))))))
               ((string= choice "STACK")
                (let* ((d (player-discard p))
                       (c1 (when card-idx-1 (nth card-idx-1 d)))
                       (c2 (when card-idx-2 (nth card-idx-2 d))))
                  (when c2
                    (setf (player-discard p) (remove c2 (player-discard p) :count 1 :test #'eq))
                    (push c2 (player-stack p)))
                  (when c1
                    (setf (player-discard p) (remove c1 (player-discard p) :count 1 :test #'eq))
                    (push c1 (player-stack p)))
                  (setf (game-message *game-state*) (format nil "~A returned discards to stack." (player-name p)))))))))
        (setf (game-effect-state *game-state*) nil)
        (advance-turn *game-state*))))
  (encode-json-to-string '((:status . "ok"))))"""
text = api_discard_pattern.sub(new_api_discard, text)

with open("server.lisp", "w") as f:
    f.write(text)
