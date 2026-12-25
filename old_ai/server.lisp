(ql:quickload :hunchentoot)
(ql:quickload :cl-json)
(ql:quickload :alexandria)

(defpackage :aces-game
  (:use :cl :hunchentoot :cl-json :alexandria))

(in-package :aces-game)

;;; --- Game Models ---

(defclass card ()
  ((suit :initarg :suit :accessor card-suit)
   (rank :initarg :rank :accessor card-rank)))

(defun make-card (suit rank)
  (make-instance 'card :suit suit :rank rank))

(defclass player ()
  ((id :initarg :id :accessor player-id)
   (name :initarg :name :accessor player-name)
   (is-pc :initarg :is-pc :accessor player-is-pc)
   (hand :initform nil :accessor player-hand)
   (stack :initform nil :accessor player-stack)
   (discard-pile :initform nil :accessor player-discard)
   (joker-val :initform nil :accessor player-joker-val)
   (has-drawn :initform nil :accessor player-has-drawn)))

(defclass game-state ()
  ((players :initform nil :accessor game-players)
   (draw-pile :initform nil :accessor game-deck)
   (discard-pile :initform nil :accessor game-discard)
   (current-player-idx :initform 0 :accessor game-current-player-idx)
   (game-message :initform "Welcome to Ace's!" :accessor game-message)
   (game-over :initform nil :accessor game-over)
   (phase :initform "MENU" :accessor game-phase)
   (turn-dir :initform 1 :accessor game-turn-dir)
   (effect-state :initform nil :accessor game-effect-state)
   (indicator-card :initform nil :accessor game-indicator-card)
   (move-count :initform 0 :accessor game-move-count)))

;;; --- JSON Encoding Rules ---
;; Tell cl-json how to encode our CLOS objects
(defmethod encode-json ((obj card) &optional (stream *json-output*))
  (with-object (stream)
    (encode-object-member "suit" (card-suit obj) stream)
    (encode-object-member "rank" (card-rank obj) stream)))

(defmethod encode-json ((obj player) &optional (stream *json-output*))
  (with-object (stream)
    (encode-object-member "id" (player-id obj) stream)
    (encode-object-member "name" (player-name obj) stream)
    (encode-object-member "isPc" (player-is-pc obj) stream)
    (encode-object-member "handSize" (length (player-hand obj)) stream)
    (encode-object-member "hand" (player-hand obj) stream)
    (encode-object-member "topStack" (first (player-stack obj)) stream)
    (encode-object-member "stackSize" (length (player-stack obj)) stream)
    (encode-object-member "stack" (player-stack obj) stream)
    (encode-object-member "discardPile" (player-discard obj) stream)))

(defmethod encode-json ((obj game-state) &optional (stream *json-output*))
  (with-object (stream)
    (encode-object-member "players" (game-players obj) stream)
    (encode-object-member "drawPileSize" (length (game-deck obj)) stream)
    (encode-object-member "bottomCard" (game-indicator-card obj) stream)
    (encode-object-member "discardPile" (game-discard obj) stream)
    (encode-object-member "currentPlayerIndex" (game-current-player-idx obj) stream)
    (encode-object-member "gameMessage" (game-message obj) stream)
    (encode-object-member "gameOver" (game-over obj) stream)
    (encode-object-member "phase" (game-phase obj) stream)
    (encode-object-member "turnDir" (game-turn-dir obj) stream)
    (encode-object-member "effectState" (game-effect-state obj) stream)
    (encode-object-member "moveCount" (game-move-count obj) stream)))

;;; --- Game Logic ---
(defvar *game-state* nil)
(defvar *game-history* (make-array 0 :adjustable t :fill-pointer 0))

(defun save-history ()
  (when *game-state*
    (vector-push-extend (encode-json-to-string *game-state*) *game-history*)
    (incf (game-move-count *game-state*))))

(defun advance-turn (state &optional (steps 1))
  (let* ((num-players (length (game-players state)))
         (dir (game-turn-dir state))
         (current (game-current-player-idx state))
         (next-idx (mod (+ current (* dir steps)) num-players)))
    (setf (game-current-player-idx state) next-idx)
    (let ((next-p (nth next-idx (game-players state))))
      (setf (player-has-drawn next-p) nil))))

(defun init-deck ()
  (let ((deck nil)
        (suits '("HEARTS" "DIAMONDS" "CLUBS" "SPADES"))
        (ranks '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")))
    (dolist (s suits)
      (dolist (r ranks)
        (push (make-card s r) deck)))
    (push (make-card "NONE" "JOKER") deck)
    (push (make-card "NONE" "JOKER") deck)
    (alexandria:shuffle deck)))

(defun replenish-deck (state)
  (let ((all-discards nil))
    (dolist (p (game-players state))
      (setf all-discards (append all-discards (player-discard p)))
      (setf (player-discard p) nil))
    (if (< (length all-discards) 13)
        (setf (game-deck state) (append all-discards (init-deck)))
        (setf (game-deck state) all-discards))
    (setf (game-deck state) (alexandria:shuffle (game-deck state)))
    (setf (game-message state) "Deck replenished!")))

(defun draw-card-from-deck (state)
  (when (null (game-deck state))
    (replenish-deck state))
  (pop (game-deck state)))

(defun init-game (player-name cpu-count)
  (setf *random-state* (make-random-state t))
  (setf (fill-pointer *game-history*) 0)
  (let ((state (make-instance 'game-state)))
    (setf (game-phase state) "PLAYING")
    
    ;; Add players
    (push (make-instance 'player :id "p1" :name player-name :is-pc t) (game-players state))
    (dotimes (i cpu-count)
      (push (make-instance 'player :id (format nil "cpu~A" (1+ i)) :name (format nil "CPU ~A" (1+ i)) :is-pc nil) (game-players state)))
    (setf (game-players state) (nreverse (game-players state)))
    
    ;; Setup deck
    (setf (game-deck state) (init-deck))
    
    ;; Draw indicator card
    (loop
      (let ((c (pop (game-deck state))))
        (if (or (string= (card-rank c) "ACE") (string= (card-rank c) "JOKER"))
            (setf (game-deck state) (append (game-deck state) (list c))) ; put at bottom
            (progn
              (setf (game-indicator-card state) c)
              (return)))))
    
    ;; Deal to stack
    (dolist (p (game-players state))
      (loop
        (let ((c (pop (game-deck state))))
          (if (or (string= (card-rank c) "ACE") (string= (card-rank c) "JOKER"))
              (setf (game-deck state) (append (game-deck state) (list c))) ; put at bottom
              (progn
                (push c (player-stack p))
                (return))))))
                
    ;; Deal to hand (0 cards as requested)
    ;; (dolist (p (game-players state))
    ;;   (dotimes (i 5)
    ;;     (push (pop (game-deck state)) (player-hand p))))
        
    (setf *game-state* state)
    (save-history)))

;;; --- CPU Logic ---
(defun get-rank-ordinal (rank-str)
  (let ((ranks '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")))
    (position rank-str ranks :test #'string=)))

(defun validate-sequence (top-rank card-rank top-joker-val &optional new-joker-val)
  (let ((t-val (if (string= top-rank "JOKER") top-joker-val top-rank))
        (c-val (if (string= card-rank "JOKER") new-joker-val card-rank)))
    (if (or (null t-val) (null c-val))
        "false"
        (if (string= t-val "ACE")
            "false"
            (let ((t-ord (get-rank-ordinal t-val))
                  (c-ord (get-rank-ordinal c-val)))
              (if (and t-ord c-ord
                       (or (= (abs (- t-ord c-ord)) 1)
                           (and (= t-ord 0) (= c-ord 12))
                           (and (= t-ord 12) (= c-ord 0))))
                  "true"
                  "false"))))))

(defun can-play-on (top-card card &optional top-joker-val new-joker-val)
  (if (null top-card)
      (not (or (string= (card-rank card) "ACE") (string= (card-rank card) "JOKER")))
      (string= "true" (validate-sequence (card-rank top-card) (card-rank card) top-joker-val new-joker-val))))

(defun distance-to-ace (ord)
  (min (- 12 ord) (+ ord 1)))

(defun stack-distance (stack joker-val)
  (let ((size (length stack)))
    (if (= size 0)
        13
        (let* ((top-card (first stack))
               (rank (card-rank top-card)))
          (if (string= rank "JOKER")
              (if joker-val
                  (distance-to-ace (get-rank-ordinal joker-val))
                  13)
              (distance-to-ace (get-rank-ordinal rank)))))))

(defun is-hoarding (hand-size dist)
  (> hand-size (* 1.5 dist)))

(defun evaluate-seven-harm (hand opponent-stack opp-joker-val)
  (let ((best-dist -1)
        (best-idx -1)
        (hand-size (length hand))
        (curr-dist (stack-distance opponent-stack opp-joker-val))
        (top-card (first opponent-stack)))
    (loop for i from 0 below hand-size do
          (let* ((card (nth i hand))
                 (rank (card-rank card)))
            (when (or (null top-card) 
                      (string= "true" (validate-sequence (card-rank top-card) rank opp-joker-val)))
              (when (not (member rank '("ACE" "JOKER" "KING" "TWO") :test #'string=))
                (let ((new-dist (distance-to-ace (get-rank-ordinal rank))))
                  (when (> new-dist curr-dist)
                    (when (> new-dist best-dist)
                      (setf best-dist new-dist)
                      (setf best-idx i))))))))
    best-idx))
(defun cpu-ideal-next-ordinal (top-card joker-val)
  (if (null top-card)
      nil
      (let ((rank (card-rank top-card)))
        (if (string= rank "JOKER")
            (if joker-val
                (let ((ord (get-rank-ordinal joker-val)))
                  (if (and ord (<= ord 6))
                      (- ord 1)
                      (if (= ord 12) 0 (+ ord 1))))
                nil)
            (let ((ord (get-rank-ordinal rank)))
              (if (and ord (<= ord 6))
                  (- ord 1)
                  (if (= ord 12) 0 (+ ord 1))))))))

(defun get-best-move (game-state my-player-idx)
  (let* ((player (nth my-player-idx (game-players game-state)))
         (hand (player-hand player))
         (stack (player-stack player))
         (top-card (first stack))
         (players (game-players game-state))
         (num-players (length players))
         (min-opp-dist 13)
         (max-opp-stack 0)
         (best-opp nil)
         (hoarder-opp nil)
         (all-harmless t))
         
    ;; Evaluate opponents
    (loop for i from 0 below num-players do
          (unless (= i my-player-idx)
            (let* ((opp (nth i players))
                   (opp-stack (player-stack opp))
                   (opp-stack-size (length opp-stack))
                   (opp-dist (stack-distance opp-stack (player-joker-val opp)))
                   (opp-hand-size (length (player-hand opp))))
                   
              (when (< opp-dist min-opp-dist)
                (setf min-opp-dist opp-dist)
                (setf best-opp opp))
              (when (> opp-stack-size max-opp-stack)
                (setf max-opp-stack opp-stack-size))
                
              ;; Hoarder check
              (when (is-hoarding opp-hand-size opp-dist)
                (setf hoarder-opp opp))
                
              ;; Harmless check
              (when (not (and (<= opp-hand-size 1) (> opp-dist 2)))
                (setf all-harmless nil)))))

    (block move-search
      ;; 1. Check for valid stack play (Highest Priority)
      (let ((ideal-ord (cpu-ideal-next-ordinal top-card (player-joker-val (nth my-player-idx players)))))
        (dolist (card hand)
          (let* ((is-joker (string= (card-rank card) "JOKER"))
                 (proposed-joker-val (when (and is-joker ideal-ord (not (member ideal-ord '(0 1 12))))
                                       (nth ideal-ord '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")))))
            (when (if is-joker
                      (and proposed-joker-val (can-play-on top-card card (player-joker-val (nth my-player-idx players)) proposed-joker-val))
                      (can-play-on top-card card (player-joker-val (nth my-player-idx players))))
              (let ((card-ord (get-rank-ordinal (card-rank card))))
                (when (or (not ideal-ord)
                          (and is-joker (not (member ideal-ord '(0 1 12))))
                          (string= (card-rank card) "ACE")
                          (and card-ord (= card-ord ideal-ord)))
                  (format t "Lisp Engine: Valid STACK PLAY ~a ~a~%" (card-rank card) (card-suit card))
                  (return-from move-search (values :play card))))))))
                
      (labels ((has-rank-in (rank-list)
                 (find-if (lambda (c) 
                            (and (member (card-rank c) rank-list :test #'string=)
                                 (or (not (string= (card-rank c) "SEVEN"))
                                     (valid-seven-p game-state c))))
                          hand)))
                       
        ;; 2A. Hoarder Defense
        (when hoarder-opp
          (format t "Lisp Engine: HOARDER DETECTED! Deploying countermeasures...~%")
          ;; Prioritize 8 to steal from hand
          (let ((card (has-rank-in '("EIGHT"))))
            (when card
              (format t "Lisp Engine: Hoarder Defense -> Discard ATTACK (8 Steal)~%")
              (return-from move-search (values :discard card))))
          ;; Prioritize 7 to sabotage stack
          (let ((card (has-rank-in '("SEVEN"))))
            (when card
              (if (>= (evaluate-seven-harm hand (player-stack hoarder-opp) (player-joker-val hoarder-opp)) 0)
                  (progn 
                    (format t "Lisp Engine: Hoarder Defense -> Discard ATTACK (7 Sabotage)~%")
                    (return-from move-search (values :discard card))))))
          ;; Prioritize SKIP to delay their massive turn
          (let ((card (has-rank-in '("FOUR" "SIX" "NINE" "JACK"))))
            (when card
              (format t "Lisp Engine: Hoarder Defense -> Discard SKIP~%")
              (return-from move-search (values :discard card)))))
                       
        ;; 2B. Critical Defense: If opponent is close to winning (<= 3 steps)
        (when (<= min-opp-dist 3)
          (let ((card (has-rank-in '("FOUR" "SIX" "NINE" "JACK"))))
            (when card
              (format t "Lisp Engine: Critical Defense -> Discard SKIP~%")
              (return-from move-search (values :discard card))))
          (let ((card (has-rank-in '("TEN" "SEVEN" "EIGHT" "JOKER"))))
            (when card
              (format t "Lisp Engine: Critical Defense -> Discard ATTACK~%")
              (return-from move-search (values :discard card)))))
          
        ;; 3. Opportunistic Attack
        (let ((card (has-rank-in '("TEN"))))
          (when (and card (>= max-opp-stack 4) (<= min-opp-dist 6))
            (format t "Lisp Engine: Discard ATTACK (Execution 10)~%")
            (return-from move-search (values :discard card))))
            
        (let ((card (has-rank-in '("SEVEN"))))
          (when card
             (if (>= (evaluate-seven-harm hand (player-stack best-opp) (player-joker-val best-opp)) 0)
                 (progn 
                    (format t "Lisp Engine: Discard ATTACK (7 with harm)~%")
                    (return-from move-search (values :discard card))))))
                    
        (let ((card (has-rank-in '("EIGHT" "JOKER"))))
          (when card
            (format t "Lisp Engine: Discard ATTACK (8/Joker)~%")
            (return-from move-search (values :discard card))))

        ;; 4. Discard Skip 
        (let ((card (has-rank-in '("FOUR" "SIX" "NINE" "JACK"))))
          (when card
            ;; Skip Conservation
            (if all-harmless
                (format t "Lisp Engine: All opponents harmless, conserving SKIP...~%")
                (progn
                  (format t "Lisp Engine: Discard SKIP~%")
                  (return-from move-search (values :discard card))))))
          
        ;; 5. Discard Draw
        (let ((card (has-rank-in '("THREE" "FIVE" "QUEEN"))))
          (when card
            (format t "Lisp Engine: Discard DRAW~%")
            (return-from move-search (values :discard card))))
          
        ;; 6. Skip / Discard Fallback
        (if (> (length hand) 3)
            (progn
              (format t "Lisp Engine: Discard NORMAL~%")
              (return-from move-search (values :discard (first hand))))
            (progn
              (format t "Lisp Engine: SKIP Turn~%")
              (return-from move-search (values :skip nil))))))))

(defun get-card-color (suit)
  (if (or (string= suit "HEARTS") (string= suit "DIAMONDS"))
      "RED"
      (if (or (string= suit "SPADES") (string= suit "CLUBS"))
          "BLACK"
          "NONE")))

(defun valid-seven-p (state card)
  (let* ((num-players (length (game-players state)))
         (under-card (game-indicator-card state)))
    (if (null under-card)
        t
        (let ((suit (card-suit card))
              (under-suit (card-suit under-card))
              (color (get-card-color (card-suit card)))
              (under-color (get-card-color (card-suit under-card))))
          (cond
            ((= num-players 2) (string= suit under-suit))
            ((= num-players 3) (string= color under-color))
            ((= num-players 4) (not (string= suit under-suit)))
            (t t))))))

(defun handle-discard (state p c)
  (let* ((hand (player-hand p))
         (rank (card-rank c))
         (num-players (length (game-players state))))
    (setf (player-hand p) (remove c hand :count 1 :test #'eq))
    (push c (player-discard p))
    (setf (game-message state) (format nil "~A discarded ~A." (player-name p) rank))
    
    (cond
      ((string= rank "THREE")
       (dotimes (i 3)
         (let ((drawn (draw-card-from-deck state)))
           (when drawn (push drawn (player-hand p)))))
       (setf (game-message state) (format nil "~A discarded 3 and drew 3 cards!" (player-name p)))
       (advance-turn state))
       
      ((string= rank "FIVE")
       (let ((drawn (draw-card-from-deck state)))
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
       (if (valid-seven-p state c)
           (setf (game-effect-state state) `((:type . "SEVEN") (:player . ,(player-id p))))
           (progn
             (setf (game-message state) (format nil "~A discarded 7 (did not match under-deck rule)." (player-name p)))
             (advance-turn state))))
       
      ((string= rank "EIGHT")
       (setf (game-effect-state state) `((:type . "EIGHT") (:player . ,(player-id p)))))
       
      ((string= rank "TEN")
       (setf (game-effect-state state) `((:type . "TEN") (:player . ,(player-id p)))))
       
      ((string= rank "QUEEN")
       (let ((top3 nil))
         (dotimes (i 3)
           (let ((drawn (draw-card-from-deck state)))
             (when drawn (push drawn top3))))
         (setf top3 (nreverse top3))
         (setf (game-effect-state state) 
               `((:type . "QUEEN") 
                 (:player . ,(player-id p))
                 (:cards . ,top3)))))
                 
      ((string= rank "JOKER")
       (if (> (length (player-discard p)) 1)
           (setf (game-effect-state state) `((:type . "JOKER") (:player . ,(player-id p))))
           (advance-turn state)))
       
      (t
       (advance-turn state)))))

(defun cpu-resolve-effect (state p)
  (let* ((effect (game-effect-state state))
         (type (cdr (assoc :type effect)))
         (players (game-players state))
         (target-opp (find-if (lambda (x) (not (string= (player-id x) (player-id p)))) players)))
    (cond
      ((string= type "SEVEN")
       (let* ((target-stack (player-stack target-opp))
              (harm-idx (evaluate-seven-harm (player-hand p) target-stack (player-joker-val target-opp)))
              (c (if (>= harm-idx 0) (nth harm-idx (player-hand p)) (first (player-hand p)))))
         (when (and c target-opp)
           (if (member (card-rank c) '("ACE" "JOKER" "KING" "TWO") :test #'string=)
               (setf c (or (find-if-not (lambda (x) (member (card-rank x) '("ACE" "JOKER" "KING" "TWO") :test #'string=)) (player-hand p)) c)))
           (setf (player-hand p) (remove c (player-hand p) :count 1 :test #'eq))
           (push c (player-stack target-opp))
           (setf (game-message state) (format nil "~A used 7 to put ~A on ~A's stack!" (player-name p) (card-rank c) (player-name target-opp)))
           (when (string= (card-rank c) "ACE")
             (setf (game-over state) t)
             (setf (game-message state) (format nil "~A Wins!" (player-name target-opp)))))))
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
         (when (>= (length (player-stack target-opp)) 4)
           (dotimes (i 3)
             (let ((c (pop (player-stack target-opp))))
               (when c (push c (player-hand p)))))
           (setf (game-message state) (format nil "~A used 10 to take 3 cards from ~A's stack!" (player-name p) (player-name target-opp))))))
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
    (advance-turn state)
    (save-history)))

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
                 (let ((c (draw-card-from-deck *game-state*)))
                   (when c
                     (push c (player-hand p))
                     (setf (game-message *game-state*) (format nil "~A drew a card." (player-name p)))))
                 (setf (player-has-drawn p) t)
                 (save-history))
                (t
                 (multiple-value-bind (action card) (get-best-move *game-state* idx)
                   (cond
                     ((eq action :play)
                      (setf (player-hand p) (remove card (player-hand p) :count 1 :test #'eq))
                      (push card (player-stack p))
                      (when (string= (card-rank card) "JOKER")
                         (let* ((old-top (second (player-stack p)))
                                (ideal (cpu-ideal-next-ordinal old-top (player-joker-val p))))
                           (when ideal
                             (let ((ranks '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")))
                               (setf (player-joker-val p) (nth ideal ranks))))))
                      (setf (game-message *game-state*) (format nil "~A played ~A." (player-name p) (card-rank card)))
                      (when (string= (card-rank card) "ACE")
                        (setf (game-over *game-state*) t)
                        (setf (game-message *game-state*) (format nil "~A Wins!" (player-name p)))))
                     ((eq action :discard)
                      (when card
                        (handle-discard *game-state* p card)))
                     ((eq action :skip)
                      (setf (game-message *game-state*) (format nil "~A skipped their turn." (player-name p)))
                      (advance-turn *game-state*)))
                    (save-history))))))))))

;;; --- API Endpoints ---
(define-easy-handler (api-state :uri "/api/state") ()
  (setf (content-type*) "application/json")
  (if *game-state*
      (progn
        (process-one-cpu-step)
        (encode-json-to-string *game-state*))
      (encode-json-to-string '((:status . "no-game")))))

(define-easy-handler (api-draw :uri "/api/draw") (player)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when (and p (not (player-has-drawn p)))
        (let ((c (draw-card-from-deck *game-state*)))
          (when c
            (push c (player-hand p))
            (setf (player-has-drawn p) t)
            (setf (game-message *game-state*) (format nil "~A drew a card." (player-name p)))
            (save-history))))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-play :uri "/api/play") (player cardIdx jokerval)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (let* ((idx (parse-integer cardIdx))
               (hand (player-hand p))
               (c (nth idx hand))
               (is-joker (string= (card-rank c) "JOKER"))
               (top-card (first (player-stack p))))
          (if (and is-joker (not top-card))
              (setf (game-message *game-state*) "Cannot start a stack with a Joker!")
              (let ((proposed-joker-val (if (and is-joker jokerval (not (string= jokerval "")))
                                            (string-upcase jokerval)
                                            (if is-joker (let ((ideal (cpu-ideal-next-ordinal top-card (player-joker-val p))))
                                                           (if ideal (nth ideal '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")) nil)) nil))))
                (if (and is-joker (or (null proposed-joker-val) (member proposed-joker-val '("ACE" "TWO" "KING") :test #'string=)))
                    (setf (game-message *game-state*) "Cannot use Joker as 2, Ace, or King!")
                    (if (not (can-play-on top-card c (player-joker-val p) proposed-joker-val))
                        (setf (game-message *game-state*) "Invalid play!")
                        (progn
                          (setf (player-hand p) (append (subseq hand 0 idx) (subseq hand (1+ idx))))
                          (push c (player-stack p))
                          (when is-joker
                            (setf (player-joker-val p) proposed-joker-val))
                          (setf (game-message *game-state*) (format nil "~A played ~A to stack." (player-name p) (card-rank c)))
                          (when (string= (card-rank c) "ACE")
                            (setf (game-over *game-state*) t)
                            (setf (game-message *game-state*) (format nil "~A Wins!" (player-name p))))
                          (save-history))))))))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-skip :uri "/api/skip") (player)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (setf (game-message *game-state*) (format nil "~A skipped their turn." (player-name p)))
        (advance-turn *game-state*)
        (save-history))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-discard :uri "/api/discard") (player cardIdx)
  (setf (content-type*) "application/json")
  (when *game-state*
    (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
      (when p
        (let* ((idx (parse-integer cardIdx))
               (hand (player-hand p))
               (c (nth idx hand)))
          (handle-discard *game-state* p c)
          (save-history)))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-resolve-effect :uri "/api/resolve-effect") ()
  (setf (content-type*) "application/json")
  (when (and *game-state* (game-effect-state *game-state*))
    (let* ((body (raw-post-data :force-text t))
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
               (setf (game-message *game-state*) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c)))
               (when (string= (card-rank c) "ACE")
                 (setf (game-over *game-state*) t)
                 (setf (game-message *game-state*) (format nil "~A Wins!" (player-name target-p)))))))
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
               (when (and (string= choice "STACK") (>= (length (player-stack target-p)) 4))
                 (dotimes (i 3)
                   (let ((c (pop (player-stack target-p))))
                     (when c (push c (player-hand p)))))
                 (setf (game-message *game-state*) (format nil "~A took 3 cards from ~A's stack!" (player-name p) (player-name target-p)))))))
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
        (advance-turn *game-state*)
        (save-history))))
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (root-route :uri "/") ()
  (handle-static-file (merge-pathnames "public/index.html" *default-pathname-defaults*)))

(define-easy-handler (api-history :uri "/api/history") ()
  (setf (content-type*) "application/json")
  (format nil "[~{~A~^,~}]" (coerce *game-history* 'list)))

(define-easy-handler (api-start :uri "/api/start") (playerName cpuCount)
  (setf (content-type*) "application/json")
  (let ((name (if (and playerName (> (length playerName) 0)) playerName "Player 1"))
        (cpus (if cpuCount (parse-integer cpuCount :junk-allowed t) 2)))
    (init-game name (or cpus 2))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-quit :uri "/api/quit") ()
  (setf (content-type*) "application/json")
  (setf *game-state* nil)
  (encode-json-to-string '((:status . "ok"))))

;;; --- Server Control ---
(defvar *server* nil)
(defun start-server (&optional (port 8080))
  (setf *random-state* (make-random-state t))
  (when *server* (stop *server*))
  (setf *server* (make-instance 'easy-acceptor :port port :document-root #P"public/"))
  (start *server*)
  (format t "Server started on port ~A~%" port))

