(ql:quickload :hunchentoot)
(ql:quickload :cl-json)
(ql:quickload :alexandria)
(ql:quickload :bordeaux-threads)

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
   (has-drawn :initform nil :accessor player-has-drawn)
   (has-played-to-stack :initform nil :accessor player-has-played-to-stack)
   (has-discarded :initform nil :accessor player-has-discarded)
   (k-level :initarg :k-level :initform 0 :accessor player-k-level)))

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
    (encode-object-member "discardPile" (player-discard obj) stream)
    (encode-object-member "kLevel" (player-k-level obj) stream)))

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
(defvar *active-client-id* nil)
(defvar *server-game-speed* 1.0d0)
(defvar *last-step-internal-time* 0)
(defvar *game-lock* (bt:make-lock "aces-game-lock"))

(defun parse-speed-seconds (speed-str)
  (when (and speed-str (> (length speed-str) 0))
    (let ((*read-eval* nil))
      (ignore-errors
        (let ((val (read-from-string speed-str)))
          (when (realp val)
            (max 0.1d0 (min 10.0d0 (float val 1.0d0)))))))))

(defun register-active-client (client speed-str)
  (when (and client (> (length client) 0))
    (setf *active-client-id* client))
  (let ((parsed-speed (parse-speed-seconds speed-str)))
    (when parsed-speed
      (setf *server-game-speed* parsed-speed))))

(defun save-history ()
  (when *game-state*
    (vector-push-extend (encode-json-to-string *game-state*) *game-history*)
    (incf (game-move-count *game-state*))
    (setf *last-step-internal-time* (get-internal-real-time))))

(defun advance-turn (state &optional (steps 1))
  (let* ((num-players (length (game-players state)))
         (dir (game-turn-dir state))
         (current (game-current-player-idx state))
         (next-idx (mod (+ current (* dir steps)) num-players)))
    (setf (game-current-player-idx state) next-idx)
    (let ((next-p (nth next-idx (game-players state))))
      (setf (player-has-drawn next-p) nil)
      (setf (player-has-played-to-stack next-p) nil)
      (setf (player-has-discarded next-p) nil))))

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

(defun init-game (player-name cpu-count &optional cpu-levels)
  (setf *random-state* (make-random-state t))
  (setf (fill-pointer *game-history*) 0)
  (let ((state (make-instance 'game-state)))
    (setf (game-phase state) "PLAYING")
    
    ;; Add players
    (push (make-instance 'player :id "p1" :name player-name :is-pc t) (game-players state))
    (dotimes (i cpu-count)
      (let* ((cpu-idx (1+ i))
             (lvl (or (nth i cpu-levels) (1+ (random 10)))) ; Preserve level if provided, else random L1 to L10
             (cpu-name (format nil "CPU ~A (L~A)" cpu-idx lvl)))
        (push (make-instance 'player :id (format nil "cpu~A" cpu-idx) :name cpu-name :is-pc nil :k-level lvl) (game-players state))))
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


(defun top-four-in-order-p (stack)
  (if (< (length stack) 4)
      nil
      (let ((non-jokers nil)
            (is-up t)
            (is-down t))
        (loop for c in stack
              for i from 0 below 4
              unless (string= (card-rank c) "JOKER")
              do (push (cons i (get-rank-ordinal (card-rank c))) non-jokers))
        (setf non-jokers (nreverse non-jokers))
        (if (< (length non-jokers) 2)
            t
            (let ((first-nj (first non-jokers)))
              (loop for nj in (rest non-jokers) do
                    (let* ((i (car first-nj))
                           (ord1 (cdr first-nj))
                           (j (car nj))
                           (ord2 (cdr nj))
                           (diff-idx (- j i)))
                      (unless (= (mod (- ord1 ord2) 13) (mod diff-idx 13))
                        (setf is-up nil))
                      (unless (= (mod (- ord1 ord2) 13) (mod (- 0 diff-idx) 13))
                        (setf is-down nil))))
              (or is-up is-down))))))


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
  (min ord (- 13 ord)))

(defun stack-distance (stack joker-val)
  (let ((size (length stack)))
    (if (= size 0)
        13
        (let* ((top-card (first stack))
               (rank (card-rank top-card))
               (eff-rank (if (string= rank "JOKER") joker-val rank))
               (ord (when eff-rank (get-rank-ordinal eff-rank))))
          (if ord
              (distance-to-ace ord)
              13)))))


(defun cpu-ideal-next-ordinal (top-card top-joker-val)
  (if (null top-card)
      12
      (let* ((rank (if (string= (card-rank top-card) "JOKER") top-joker-val (card-rank top-card)))
             (ord (when rank (get-rank-ordinal rank))))
        (if (null ord)
            12
            (if (<= ord 6)
                (1- ord)
                (if (= ord 12) 0 (1+ ord)))))))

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

(defun six-nine-skip-count (num-players)
  (max 1 (floor (1- num-players) 2)))

(defun queen-keep-count (num-players)
  (max 1 (floor num-players 2)))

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
       (setf (game-message state) (format nil "~A used Time Traveler, got stuck in a loop, and picked up 3 cards!" (player-name p)))
       (advance-turn state))
       
      ((string= rank "FIVE")
       (let ((drawn (draw-card-from-deck state)))
         (when drawn (push drawn (player-hand p))))
       (setf (game-message state) (format nil "~A used Time Traveler, but only had time to draw 1 card!" (player-name p)))
       (advance-turn state))
       
      ((string= rank "FOUR")
       (setf (game-message state) (format nil "~A discarded 4! Skipped back to ~A!" (player-name p) (player-name p)))
       (advance-turn state num-players))
           
      ((or (string= rank "SIX") (string= rank "NINE"))
       (let ((skips (six-nine-skip-count num-players)))
         (setf (game-message state)
               (format nil "~A discarded ~A! Skip ~A ~A!"
                       (player-name p) rank skips (if (= skips 1) "player" "players")))
         (advance-turn state (1+ skips))))
       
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
       (let* ((peek-count num-players)
              (keep-count (queen-keep-count num-players))
              (peeked nil))
         (dotimes (i peek-count)
           (let ((drawn (draw-card-from-deck state)))
             (when drawn (push drawn peeked))))
         (setf peeked (nreverse peeked))
         (let* ((actual-keep (min keep-count (length peeked)))
                (actual-put-back (- (length peeked) actual-keep)))
           (setf (game-effect-state state)
                 `((:type . "QUEEN")
                   (:player . ,(player-id p))
                   (:cards . ,peeked)
                   (:keep-count . ,actual-keep)
                   (:put-back-count . ,actual-put-back))))))
                 
      ((string= rank "JOKER")
       (if (> (length (player-discard p)) 1)
           (setf (game-effect-state state) `((:type . "JOKER") (:player . ,(player-id p))))
           (advance-turn state)))
       
      (t
       (advance-turn state)))))

;;; --- New Cognitive Hierarchy CPU Logic ---
(defun opp-threat (opp joker-val)
  ;; Calculate an opponent's threat level based on their stack and hand size.
  ;; Stack distance: smaller is more dangerous. Dist 13 is max, 1 is min.
  ;; So progress = (14 - dist). Hand size is also dangerous.
  (let* ((dist (stack-distance (player-stack opp) joker-val))
         (stack-prog (if (= dist 0) 14 (- 14 dist)))
         (hand-size (length (player-hand opp))))
    ;; Threat = Stack Progress + (Hand Size * 0.5)
    (+ stack-prog (* 0.5 hand-size))))

(defun get-highest-threat-opp (state me)
  (let ((highest-threat -1)
        (best-opp nil))
    (dolist (p (game-players state))
      (when (not (string= (player-id p) (player-id me)))
        (let ((threat (opp-threat p (player-joker-val p))))
          (when (> threat highest-threat)
            (setf highest-threat threat)
            (setf best-opp p)))))
    best-opp))

(defun get-highest-stack-opp (state me)
  (let ((closest-dist 14)
        (best-opp nil))
    (dolist (p (game-players state))
      (when (not (string= (player-id p) (player-id me)))
        (let ((dist (stack-distance (player-stack p) (player-joker-val p))))
          (when (< dist closest-dist)
            (setf closest-dist dist)
            (setf best-opp p)))))
    best-opp))


(defun opp-hoard-threat (opp joker-val)
  ;; L5 targets hoarders. Hand size is extremely dangerous.
  (let* ((dist (stack-distance (player-stack opp) joker-val))
         (stack-prog (if (= dist 0) 14 (- 14 dist)))
         (hand-size (length (player-hand opp))))
    ;; Threat = Stack Progress + (Hand Size * 2.0) ; heavy weight on hand size
    (+ stack-prog (* 2.0 hand-size))))

(defun get-highest-hoarder-opp (state me)
  (let ((highest-threat -1)
        (best-opp nil))
    (dolist (p (game-players state))
      (when (not (string= (player-id p) (player-id me)))
        (let ((threat (opp-hoard-threat p (player-joker-val p))))
          (when (> threat highest-threat)
            (setf highest-threat threat)
            (setf best-opp p)))))
    best-opp))

(defun get-best-ten-target-opp (state me lvl)
  (let ((highest-threat -1)
        (best-opp nil)
        (my-ideal (cpu-ideal-next-ordinal (first (player-stack me)) (player-joker-val me))))
    (dolist (p (game-players state))
      (when (and (not (string= (player-id p) (player-id me)))
                 (>= (length (player-stack p)) 4)
                 (top-four-in-order-p (player-stack p)))
        (let ((threat (opp-threat p (player-joker-val p)))
              (has-wanted nil))
          ;; L7: 10 strategy - check if they have cards we want
          (when (>= lvl 7)
            (let* ((stack (player-stack p))
                   (top3 (subseq stack 0 (min 3 (length stack)))))
              (dolist (c top3)
                (when (and my-ideal (eql (get-rank-ordinal (card-rank c)) my-ideal))
                  (setf has-wanted t)))))
          
          (when has-wanted (setf threat (+ threat 1000))) ; prioritize heavily
          
          (when (> threat highest-threat)
            (setf highest-threat threat)
            (setf best-opp p)))))
    best-opp))

(defun get-next-player (state me)
  (let* ((players (game-players state))
         (num (length players))
         (dir (game-turn-dir state))
         (idx (position me players :test #'equalp)))
    (nth (mod (+ idx dir) num) players)))

;; --- Discard Target Helpers ---
(defun get-discard-choice-8 (state me opp lvl)
  (cond
    ((= lvl 1) "DISCARD")
    ((= lvl 2) 
     (if (> (length (player-stack opp)) 1) "STACK" "HAND"))
    ((>= lvl 7)
     ;; 8 hand strategy: if need card is likely to be in hand steal to get it
     (let* ((my-play (find-valid-play (player-hand me) (player-stack me) (player-joker-val me)))
            (opp-ideal (cpu-ideal-next-ordinal (first (player-stack opp)) (player-joker-val opp)))
            (my-ideal (cpu-ideal-next-ordinal (first (player-stack me)) (player-joker-val me))))
       (if (and (not my-play) 
                (or (eql my-ideal opp-ideal) (> (length (player-hand opp)) 3)))
           "HAND"
           (if (> (length (player-stack opp)) 1) "STACK" "HAND"))))
    (t "HAND")))

(defun get-discard-choice-10 (state me opp lvl)
  (if (top-four-in-order-p (player-stack opp))
      "STACK"
      "DISCARD"))

(defun evaluate-seven-giveaway-card (c opp)
  (if (or (string= (card-rank c) "JOKER") (string= (card-rank c) "ACE"))
      -1000
      (let* ((ord (get-rank-ordinal (card-rank c)))
             (base-dist (distance-to-ace ord))
             (score (* base-dist 10))
             (stack (player-stack opp))
             (top (first stack)))
        (when top
          (let* ((top-ord (if (string= (card-rank top) "JOKER")
                              (get-rank-ordinal (player-joker-val opp))
                              (get-rank-ordinal (card-rank top))))
                 (dir (get-stack-direction stack)))
            (when top-ord
              (let ((going-up (if (not (null dir)) 
                                  (eq dir :up)
                                  (> top-ord 6))))
                ;; Hard rule: Never give a card that acts as a valid step towards the Ace in their current direction!
                (when (and going-up (> ord top-ord))
                  (return-from evaluate-seven-giveaway-card -500))
                (when (and (not going-up) (< ord top-ord))
                  (return-from evaluate-seven-giveaway-card -500))
                  
                ;; Hard rule: Never give a card that puts them closer or equal to the Ace in absolute terms!
                (when (<= (distance-to-ace ord) (distance-to-ace top-ord))
                  (return-from evaluate-seven-giveaway-card -500))
                  
                (let* ((steps-if-up (- 13 ord))
                       (steps-if-down ord)
                       (dir-multiplier (* 0.5 base-dist)))
                  (if going-up
                      (incf score (* steps-if-up dir-multiplier))
                      (incf score (* steps-if-down dir-multiplier))))))))
        score)))

(defun best-seven-giveaway-score (hand opp)
  (let ((best -1000))
    (loop for c in hand
          unless (string= (card-rank c) "SEVEN")
          do (setf best (max best (evaluate-seven-giveaway-card c opp))))
    best))

(defun build-effect-payload (card-rank me state lvl)
  (let ((opp (cond ((= lvl 5) (get-highest-hoarder-opp state me))
                   ((>= lvl 2) (get-highest-threat-opp state me))
                   (t (get-highest-stack-opp state me)))))
    (cond
      ((string= card-rank "SEVEN")
       (let ((hand (player-hand me))
             (card-idx 0)
             (best-score -1000)
             (best-target opp))
         (dolist (target-p (game-players state))
           (when (not (string= (player-id target-p) (player-id me)))
             (loop for i from 0 below (length hand) do
                   (let* ((c (nth i hand))
                          (r (card-rank c)))
                     (when (not (string= r "JOKER"))
                       (let ((score (evaluate-seven-giveaway-card c target-p)))
                         (when (> score best-score)
                           (setf best-score score)
                           (setf card-idx i)
                           (setf best-target target-p))))))))
         (format nil "{\"player\":\"~A\", \"target-id\":\"~A\", \"card-idx\":~A}" 
                 (player-id me) (if best-target (player-id best-target) "") card-idx)))
      ((string= card-rank "EIGHT")
       (format nil "{\"player\":\"~A\", \"target-id\":\"~A\", \"choice\":\"~A\"}" 
               (player-id me) (if opp (player-id opp) "") (if opp (get-discard-choice-8 state me opp lvl) "HAND")))
      ((string= card-rank "TEN")
       (let* ((ten-opp (or (get-best-ten-target-opp state me lvl) opp))
              (choice (if (and ten-opp (top-four-in-order-p (player-stack ten-opp))) "STACK" "DISCARD")))
         (format nil "{\"player\":\"~A\", \"target-id\":\"~A\", \"choice\":\"~A\"}" 
                 (player-id me) (if ten-opp (player-id ten-opp) "") choice)))
      ((string= card-rank "QUEEN")
       (let* ((effect (game-effect-state state))
              (cards (cdr (assoc :cards effect)))
              (num-cards (length cards))
              (keep-count (min (or (cdr (assoc :keep-count effect))
                                   (queen-keep-count (length (game-players state))))
                               num-cards))
              (my-ideal (cpu-ideal-next-ordinal (first (player-stack me)) (player-joker-val me)))
              (next-p (get-next-player state me))
              (next-ideal (when next-p (cpu-ideal-next-ordinal (first (player-stack next-p)) (player-joker-val next-p))))
              (scored nil))
         (loop for i from 0 below num-cards do
               (let* ((c (nth i cards))
                      (r (card-rank c))
                      (c-ord (get-rank-ordinal r))
                      (score (cond
                               ((and (= lvl 5) (string= r "EIGHT")) 100) ; L5 digs for 8
                               ((and (= lvl 4) (member r '("EIGHT" "TEN" "THREE" "FIVE") :test #'string=)) 50) ; L4 digs for hoard cards
                               ((and (= lvl 3) (member r '("SEVEN" "JACK" "FOUR") :test #'string=)) 50) ; L3 digs for disruption
                               ((string= r "JOKER") 80)
                               (t (or c-ord 0)))))
                 (when (and my-ideal c-ord (= c-ord my-ideal))
                   (incf score 90))
                 (when (>= lvl 7)
                   (when (and next-ideal c-ord (= c-ord next-ideal))
                     (incf score 50))
                   (when (and (null (player-hand me)) (string= r "EIGHT"))
                     (incf score 100)))
                 (push (cons i score) scored)))
         (setf scored (sort scored #'> :key #'cdr))
         (let* ((keep-indices (mapcar #'car (subseq scored 0 keep-count)))
                (put-back-indices (loop for i from 0 below num-cards
                                        unless (member i keep-indices)
                                        collect i)))
           (when (and (>= lvl 7) (>= (length put-back-indices) 2))
             (flet ((danger-to-next (idx)
                      (let* ((c (nth idx cards))
                             (r (card-rank c))
                             (c-ord (get-rank-ordinal r))
                             (danger 0))
                        (when (and next-ideal c-ord (= c-ord next-ideal))
                          (incf danger 100))
                        (when (string= r "JOKER")
                          (incf danger 80))
                        (when (string= r "FOUR")
                          (incf danger 60))
                        (when (and (null (player-hand me)) (string= r "EIGHT"))
                          (incf danger 50))
                        danger)))
               (setf put-back-indices (sort put-back-indices #'< :key #'danger-to-next))))
           (format nil "{\"player\":\"~A\", \"keepIndices\":[~{~A~^,~}], \"putBackIndices\":[~{~A~^,~}]}"
                   (player-id me) keep-indices put-back-indices))))
      ((string= card-rank "JOKER")
       ;; Pick to take from discard to hand
       (let* ((d (player-discard me))
              (idx (if (>= lvl 3)
                       ;; L3 looks for Q or 8
                       (or (position "QUEEN" d :key #'card-rank :test #'string=)
                           (position "EIGHT" d :key #'card-rank :test #'string=)
                           0)
                       0)))
         (format nil "{\"player\":\"~A\", \"choice\":\"HAND\", \"card-idx-1\":~A}" (player-id me) (or idx 0))))
      (t "{}"))))

(defun choose-best-direction (hand top-ord)
  (let* ((steps-up (mod (- 0 top-ord) 13))
         (steps-up (if (= steps-up 0) 13 steps-up))
         (steps-down (mod (- top-ord 0) 13))
         (steps-down (if (= steps-down 0) 13 steps-down))
         (count-up 0)
         (count-down 0))
    (loop for i from 1 to steps-up do
          (let ((target-ord (mod (+ top-ord i) 13)))
            (when (find target-ord hand :key (lambda (c) (if (string= (card-rank c) "JOKER") -1 (get-rank-ordinal (card-rank c)))))
              (incf count-up))))
    (loop for i from 1 to steps-down do
          (let ((target-ord (mod (- top-ord i) 13)))
            (when (find target-ord hand :key (lambda (c) (if (string= (card-rank c) "JOKER") -1 (get-rank-ordinal (card-rank c)))))
              (incf count-down))))
    (let* ((eff-up (- steps-up count-up))
           (eff-down (- steps-down count-down)))
      (if (< eff-down eff-up)
          :down
          (if (< eff-up eff-down)
              :up
              (if (< steps-down steps-up)
                  :down
                  :up))))))

(defun get-stack-direction (stack)
  (let ((non-jokers nil))
    (loop for c in stack
          for i from 0
          unless (string= (card-rank c) "JOKER")
          do (push (cons i (get-rank-ordinal (card-rank c))) non-jokers))
    (setf non-jokers (nreverse non-jokers))
    (if (< (length non-jokers) 2)
        nil
        (let* ((first-nj (first non-jokers))
               (second-nj (second non-jokers))
               (i (car first-nj))
               (ord1 (cdr first-nj))
               (j (car second-nj))
               (ord2 (cdr second-nj))
               (diff-idx (- j i)))
          (cond
            ((= (mod (- ord1 ord2) 13) (mod diff-idx 13)) :up)
            ((= (mod (- ord1 ord2) 13) (mod (- 0 diff-idx) 13)) :down)
            (t nil))))))

(defun find-valid-play (hand stack joker-val)
  ;; Returns (index . proposed-joker-val) of first valid play
  (let* ((top (first stack))
         (dir (when top
                (let ((top-ord (if (string= (card-rank top) "JOKER") 
                                   (get-rank-ordinal joker-val) 
                                   (get-rank-ordinal (card-rank top)))))
                  (when top-ord
                    (choose-best-direction hand top-ord))))))
    (loop for i from 0 below (length hand) do
          (let* ((c (nth i hand))
                 (r (card-rank c)))
            (if (string= r "JOKER")
                ;; try bridging
                (dolist (v '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING"))
                  (when (not (member v '("TWO" "ACE" "KING") :test #'string=))
                    (when (can-play-on top c joker-val v)
                      (let* ((top-ord (when top (if (string= (card-rank top) "JOKER") 
                                                    (get-rank-ordinal joker-val) 
                                                    (get-rank-ordinal (card-rank top)))))
                             (v-ord (get-rank-ordinal v))
                             (is-valid-dir (or (null dir)
                                               (null top-ord)
                                               (if (eq dir :up)
                                                   (= (mod (- v-ord top-ord) 13) 1)
                                                   (= (mod (- top-ord v-ord) 13) 1)))))
                        (when is-valid-dir
                          (return-from find-valid-play (cons i v)))))))
                ;; normal card
                (when (can-play-on top c joker-val nil)
                  (let* ((top-ord (when top (if (string= (card-rank top) "JOKER") 
                                                (get-rank-ordinal joker-val) 
                                                (get-rank-ordinal (card-rank top)))))
                         (c-ord (get-rank-ordinal r))
                         (is-valid-dir (or (null dir)
                                           (null top-ord)
                                           (if (eq dir :up)
                                               (= (mod (- c-ord top-ord) 13) 1)
                                               (= (mod (- top-ord c-ord) 13) 1)))))
                    (when is-valid-dir
                      (return-from find-valid-play (cons i nil))))))))
    nil))

(defun score-discard-card (r c state me opp lvl kamikaze top-ord dir val hand)
  (if (member r '("ACE" "TWO" "KING") :test #'string=)
      -1000000
      (progn
        (cond
          ((string= r "JOKER") (setf val (- val 60)))
          ((member r '("THREE" "FIVE") :test #'string=) 
           (incf val (cond ((= lvl 4) 30) ((= lvl 2) 20) (t 10)))) ; Hoarder & Sandbagger values draw
          ((string= r "FOUR")
           (incf val (cond ((= lvl 3) 28) (t 22)))) ; Skip back to self (extra turn)
          ((member r '("SIX" "NINE") :test #'string=)
           (incf val (+ (cond ((= lvl 3) 15) (t 8))
                        (* 4 (1- (six-nine-skip-count (length (game-players state)))))))) ; Scales with player count
          ((string= r "SEVEN") 
           (if (valid-seven-p state c)
               (let ((best-give (if opp (best-seven-giveaway-score hand opp) -1000))
                     (has-valid-give (some (lambda (hc) (and (not (eq hc c)) (not (string= (card-rank hc) "ACE")) (not (string= (card-rank hc) "JOKER")))) hand)))
                 (if (and has-valid-give (>= best-give 0))
                     (let ((base-val (cond 
                                       ((and (= lvl 5) opp (>= (length (player-hand opp)) 6)) -10) ; Devalues 7 against hoarders (they have no stack)
                                       ((= lvl 4) 5)   ; L4 devalues 7 to avoid attention
                                       ((= lvl 3) 30)  ; L3 values 7 highly to ruin stacks
                                       (t 15))))       ; Base
                       (incf val (+ base-val (floor best-give))))
                     (setf val -1000000)))
               (decf val 5)))
          ((string= r "TEN")
           (if (some (lambda (p2) (and (not (string= (player-id p2) (player-id me))) (top-four-in-order-p (player-stack p2)))) (game-players state))
               (incf val (cond ((= lvl 4) 30) ((= lvl 2) 25) (t 20))) ; Stealing to hand helps L4 & L2
               (setf val -1000000)))
          ((string= r "EIGHT") 
           (incf val (cond 
                       ((and (= lvl 5) opp (>= (length (player-hand opp)) 6)) 40) ; Anti-hoarder extreme value
                       ((= lvl 4) 30) ; Hoarder values steal to build hand
                       ((= lvl 2) 25) ; Sandbagger values steal
                       (t 20))))
          ((string= r "QUEEN")
           (incf val (+ (cond ((or (= lvl 4) (= lvl 5)) 25) (t 12))
                        (* 6 (1- (queen-keep-count (length (game-players state)))))))) ; L4/L5 use Q heavily to dig; scales with player count
          ((string= r "JACK") 
           (incf val (cond ((and (= lvl 3) (<= (length (game-players state)) 2)) 15)
                           ((= lvl 3) 12) 
                           (t 5)))) ; L3 likes skip/reverse
          (t (decf val 5)))
        
        ;; L8, L9, L10 adjustments
        (when (= lvl 8)
          ;; Information Tracker: penalizes 7 and 8 slightly to avoid using them randomly unless Kamikaze
          (when (and (member r '("SEVEN" "EIGHT") :test #'string=) (not kamikaze))
            (decf val 10)))
        (when (= lvl 9)
          ;; Meta-Manipulator: Noise-Maker & Ghost. Heavily values 3s and 5s to churn deck, randomly boosts others
          (when (member r '("THREE" "FIVE") :test #'string=)
            (incf val 35))
          (when (member r '("TEN" "JACK" "QUEEN") :test #'string=)
            (incf val (random 15))))
        (when (= lvl 10)
          ;; Nash Approximator: Flawless defense and Alliance Builder (avoids hitting 2nd place if L10 is 3rd, effectively letting them fight)
          (let* ((top-opp (get-highest-threat-opp state me))
                 (opp-dist (if top-opp (stack-distance (player-stack top-opp) (player-joker-val top-opp)) 14)))
            (when (and top-opp (<= opp-dist 2) (member r '("JACK" "SIX" "NINE" "FOUR") :test #'string=))
              (incf val 50))))
        
        ;; Sequence card protection
        (when (and top-ord dir (not (string= r "JOKER")))
          (let* ((c-ord (get-rank-ordinal r))
                 (is-needed (if (eq dir :up)
                                (> c-ord top-ord)
                                (and (> c-ord 0) (< c-ord top-ord)))))
            (if is-needed
                (if kamikaze
                    (decf val 50)  
                    (decf val 500)) 
                (incf val 2))))
        val)))

(defun find-best-discard (hand state me lvl)
  ;; Returns index of card to discard, or nil if none should be discarded
  (let* ((best-idx nil)
         (best-val -1000000)
         (stack (player-stack me))
         (top (first stack))
         (dir (when top
                (let ((top-ord (if (string= (card-rank top) "JOKER") 
                                   (get-rank-ordinal (player-joker-val me)) 
                                   (get-rank-ordinal (card-rank top)))))
                  (when top-ord
                    (choose-best-direction hand top-ord)))))
         (top-ord (when top (if (string= (card-rank top) "JOKER") 
                                (get-rank-ordinal (player-joker-val me)) 
                                (get-rank-ordinal (card-rank top)))))
         (opp (cond ((= lvl 5) (get-highest-hoarder-opp state me)) ((>= lvl 2) (get-highest-threat-opp state me)) (t (get-highest-stack-opp state me))))
         (kamikaze (let ((opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14)))
                     (<= opp-dist 2))))
    (loop for i from 0 below (length hand) do
          (let* ((c (nth i hand))
                 (r (card-rank c))
                 (val (if (= lvl 0) (random 10) 0))
                 (final-val (score-discard-card r c state me opp lvl kamikaze top-ord dir val hand)))
            (when (or (null best-idx) (> final-val best-val))
              (setf best-val final-val)
              (setf best-idx i))))
    (if (> best-val 0)
        best-idx
        nil)))

(defun make-discard-action (state p lvl)
  (let ((idx (find-best-discard (player-hand p) state p lvl)))
    (if idx
        (list "discard" idx)
        (list "skip"))))

;; --- K-Level Strategies ---
(defun should-stop-at-3-p (p)
  ;; Micro-tactic: Stop at 3 cards in stack to avoid 10s, unless we can burst to win
  (and (>= (length (player-stack p)) 3)
       (< (length (player-hand p)) (stack-distance (player-stack p) (player-joker-val p)))))


(defun cpu-level-0-turn (state p)
  ;; L0: Play random valid card, or random discard
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p))))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 0)))))

(defun cpu-level-1-turn (state p)
  ;; L1: Greedy. Always play to stack if possible. Else discard best card.
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p))))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 1)))))

(defun cpu-level-2-turn (state p)
  ;; L2: Sandbagger. Holds cards if stack is low unless it has burst.
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
        (hand-size (length (player-hand p)))
        (dist (stack-distance (player-stack p) (player-joker-val p))))
    (if play
        (if (or (and (> dist 5) (< hand-size 5) (not (player-has-played-to-stack p)))
                (should-stop-at-3-p p))
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 2))
            (list "play" (car play) (cdr play)))
        (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 2)))))

(defun cpu-level-3-turn (state p)
  ;; L3: Mastermind. Knows L2 sandbags. Balances stack and hand.
  ;; Implements Endgame King-Making and Threat disruption.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-threat-opp state p))
         (opp-threat-val (if opp (opp-threat opp (player-joker-val opp)) 0))
         (opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14)))
    (if (and opp (<= opp-dist 2) (not (player-has-played-to-stack p)))
        ;; Endgame King-Making: Opponent is about to win! Kamikaze!
        ;; Discard a Reverse (J) or Skip (4,6,9) to manipulate turn order away from them.
        (let ((j-idx (position "JACK" (player-hand p) :key #'card-rank :test #'string=))
              (skip-idx (or (position "FOUR" (player-hand p) :key #'card-rank :test #'string=)
                            (position "NINE" (player-hand p) :key #'card-rank :test #'string=)
                            (position "SIX" (player-hand p) :key #'card-rank :test #'string=))))
          (cond
            (j-idx (list "discard" j-idx))
            (skip-idx (list "discard" skip-idx))
            (t (if play (list "play" (car play) (cdr play)) (make-discard-action state p 3)))))
        ;; Normal L3 logic
        (if play
            (if (or (and (> opp-threat-val 15) (not (player-has-played-to-stack p)))
                    (should-stop-at-3-p p))
                (if (and (player-has-played-to-stack p) (should-stop-at-3-p p))
                    (list "skip")
                    ;; If opponent is huge threat, use tactical discard like 7, 8 or 10 if we have it!
                    (let ((seven-idx (position-if (lambda (c) (and (string= (card-rank c) "SEVEN") (valid-seven-p state c))) (player-hand p)))
                          (eight-idx (position "EIGHT" (player-hand p) :key #'card-rank :test #'string=))
                          (ten-idx (position "TEN" (player-hand p) :key #'card-rank :test #'string=)))
                      (cond
                        ((and seven-idx (> (best-seven-giveaway-score (player-hand p) opp) 10))
                         (list "discard" seven-idx))
                        (eight-idx (list "discard" eight-idx))
                        ((and ten-idx (some (lambda (p2) (and (not (string= (player-id p2) (player-id p))) (top-four-in-order-p (player-stack p2)))) (game-players state)))
                         (list "discard" ten-idx))
                        (t (if (should-stop-at-3-p p)
                               (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 3))
                               (list "play" (car play) (cdr play)))))))
                ;; Otherwise play normally, unless baiting (could hold if we wanted, but play for now)
                (list "play" (car play) (cdr play)))
            ;; No play available, discard strategically
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 3))))))

(defun cpu-level-4-turn (state p)
  ;; L4: The Deceiver. Assumes opponents are L3.
  ;; Hides threat by staying below L3's radar (threat <= 15, dist > 2) until ready to burst.
  ;; Free-rides on L3's kamikaze if there are > 2 players.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-threat-opp state p))
         (opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14))
         (my-dist (stack-distance (player-stack p) (player-joker-val p)))
         (my-hand-size (length (player-hand p)))
         (num-players (length (game-players state))))
    
    (if (and opp (<= opp-dist 2) (not (player-has-played-to-stack p)))
        ;; Opponent about to win.
        (if (> num-players 2)
            ;; Free-riding: let L3 deal with it. Play normally or discard safely.
            (if play (list "play" (car play) (cdr play)) (make-discard-action state p 4))
            ;; 1v1: Must kamikaze ourselves.
            (let ((j-idx (position "JACK" (player-hand p) :key #'card-rank :test #'string=))
                  (skip-idx (or (position "FOUR" (player-hand p) :key #'card-rank :test #'string=)
                                (position "NINE" (player-hand p) :key #'card-rank :test #'string=)
                                (position "SIX" (player-hand p) :key #'card-rank :test #'string=))))
              (cond
                (j-idx (list "discard" j-idx))
                (skip-idx (list "discard" skip-idx))
                (t (if play (list "play" (car play) (cdr play)) (make-discard-action state p 4))))))
        
        ;; Normal L4 logic
        (if play
            (let* ((next-dist (if play (1- my-dist) my-dist))
                   (next-threat (+ (if (= next-dist 0) 14 (- 14 next-dist)) (* 0.5 (1- my-hand-size)))))
              (if (or (and (not (player-has-played-to-stack p)) 
                           (< my-hand-size my-dist) ; Can't guarantee a burst win
                           (or (> next-threat 15) (<= next-dist 2))) ; Playing would make us a target
                      (should-stop-at-3-p p))
                  ;; Stealth mode: hold back and discard to avoid L3's wrath
                  (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 4))
                  ;; Otherwise safe to play
                  (list "play" (car play) (cdr play))))
            ;; No play available
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 4))))))

(defun cpu-level-5-turn (state p)
  ;; L5: The Profiler / Anti-Hoarder. Assumes opponents are L4 (hoarders) or L3 (disruptors).
  ;; Modifies threat assessment to punish massive hand sizes (Hoarders).
  ;; If table is entirely passive (all L2/L4 hoarding), L5 might just rush like L1.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-hoarder-opp state p))
         (opp-hoard-val (if opp (opp-hoard-threat opp (player-joker-val opp)) 0))
         (opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14)))
    
    (if (and opp (<= opp-dist 2) (not (player-has-played-to-stack p)))
        ;; Endgame King-Making: Someone is about to win. Kamikaze!
        (let ((j-idx (position "JACK" (player-hand p) :key #'card-rank :test #'string=))
              (skip-idx (or (position "FOUR" (player-hand p) :key #'card-rank :test #'string=)
                            (position "NINE" (player-hand p) :key #'card-rank :test #'string=)
                            (position "SIX" (player-hand p) :key #'card-rank :test #'string=))))
          (cond
            (j-idx (list "discard" j-idx))
            (skip-idx (list "discard" skip-idx))
            (t (if play (list "play" (car play) (cdr play)) (make-discard-action state p 5)))))
        
        ;; Normal L5 logic
        (if play
            (if (or (and (> opp-hoard-val 20) (not (player-has-played-to-stack p)))
                    (should-stop-at-3-p p)) 
                (if (and (player-has-played-to-stack p) (should-stop-at-3-p p))
                    (list "skip")
                    ;; L4 Hoarder detected! (Threat > 20 means huge hand or very close)
                    ;; L5 aggressively uses 8s to steal their hoarded cards! Or 10s if stack is vulnerable.
                    (let ((eight-idx (position "EIGHT" (player-hand p) :key #'card-rank :test #'string=))
                          (ten-idx (position "TEN" (player-hand p) :key #'card-rank :test #'string=))
                          (seven-idx (position-if (lambda (c) (and (string= (card-rank c) "SEVEN") (valid-seven-p state c))) (player-hand p))))
                      (cond
                        (eight-idx (list "discard" eight-idx)) ; Steal from hand
                        ((and ten-idx (some (lambda (p2) (and (not (string= (player-id p2) (player-id p))) (top-four-in-order-p (player-stack p2)))) (game-players state)))
                         (list "discard" ten-idx))     ; Steal from stack
                        ((and seven-idx (> (best-seven-giveaway-score (player-hand p) opp) 10))
                         (list "discard" seven-idx))           ; Ruin stack
                        (t (if (should-stop-at-3-p p)
                               (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 5))
                               (list "play" (car play) (cdr play)))))))
                
                ;; Counter-meta: if no immediate threat, L5 plays greedy (like L1) to rush the win 
                ;; while L4s are busy sandbagging.
                (list "play" (car play) (cdr play)))
            
            ;; No play available
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 5))))))

(defun cpu-level-6-turn (state p)
  ;; L6: The Profiler / Anti-Hoarder. Assumes opponents are L4 (hoarders) or L3 (disruptors).
  ;; Modifies threat assessment to punish massive hand sizes (Hoarders).
  ;; If table is entirely passive (all L2/L4 hoarding), L6 might just rush like L1.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-hoarder-opp state p))
         (opp-hoard-val (if opp (opp-hoard-threat opp (player-joker-val opp)) 0))
         (opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14)))
    
    (if (and opp (<= opp-dist 2) (not (player-has-played-to-stack p)))
        ;; Endgame King-Making: Someone is about to win. Kamikaze!
        (let ((j-idx (position "JACK" (player-hand p) :key #'card-rank :test #'string=))
              (skip-idx (or (position "FOUR" (player-hand p) :key #'card-rank :test #'string=)
                            (position "NINE" (player-hand p) :key #'card-rank :test #'string=)
                            (position "SIX" (player-hand p) :key #'card-rank :test #'string=))))
          (cond
            (j-idx (list "discard" j-idx))
            (skip-idx (list "discard" skip-idx))
            (t (if play (list "play" (car play) (cdr play)) (make-discard-action state p 6)))))
        
        ;; Normal L6 logic
        (if play
            (if (or (and (> opp-hoard-val 20) (not (player-has-played-to-stack p)))
                    (should-stop-at-3-p p)) 
                (if (and (player-has-played-to-stack p) (should-stop-at-3-p p))
                    (list "skip")
                    ;; L4 Hoarder detected! (Threat > 20 means huge hand or very close)
                    ;; L6 aggressively uses 8s to steal their hoarded cards! Or 10s if stack is vulnerable.
                    (let ((eight-idx (position "EIGHT" (player-hand p) :key #'card-rank :test #'string=))
                          (ten-idx (position "TEN" (player-hand p) :key #'card-rank :test #'string=))
                          (seven-idx (position-if (lambda (c) (and (string= (card-rank c) "SEVEN") (valid-seven-p state c))) (player-hand p))))
                      (cond
                        (eight-idx (list "discard" eight-idx)) ; Steal from hand
                        ((and ten-idx (some (lambda (p2) (and (not (string= (player-id p2) (player-id p))) (top-four-in-order-p (player-stack p2)))) (game-players state)))
                         (list "discard" ten-idx))     ; Steal from stack
                        ((and seven-idx (> (best-seven-giveaway-score (player-hand p) opp) 10))
                         (list "discard" seven-idx))           ; Ruin stack
                        (t (if (should-stop-at-3-p p)
                               (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 6))
                               (list "play" (car play) (cdr play)))))))
                
                ;; Counter-meta: if no immediate threat, L6 plays greedy (like L1) to rush the win 
                ;; while L4s are busy sandbagging.
                (list "play" (car play) (cdr play)))
            
            ;; No play available
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 6))))))

(defun cpu-level-7-turn (state p)
  ;; L7: The Profiler / Anti-Hoarder. Assumes opponents are L4 (hoarders) or L3 (disruptors).
  ;; Modifies threat assessment to punish massive hand sizes (Hoarders).
  ;; If table is entirely passive (all L2/L4 hoarding), L7 might just rush like L1.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-hoarder-opp state p))
         (opp-hoard-val (if opp (opp-hoard-threat opp (player-joker-val opp)) 0))
         (opp-dist (if opp (stack-distance (player-stack opp) (player-joker-val opp)) 14)))
    
    (if (and opp (<= opp-dist 2) (not (player-has-played-to-stack p)))
        ;; Endgame King-Making: Someone is about to win. Kamikaze!
        (let ((j-idx (position "JACK" (player-hand p) :key #'card-rank :test #'string=))
              (skip-idx (or (position "FOUR" (player-hand p) :key #'card-rank :test #'string=)
                            (position "NINE" (player-hand p) :key #'card-rank :test #'string=)
                            (position "SIX" (player-hand p) :key #'card-rank :test #'string=))))
          (cond
            (j-idx (list "discard" j-idx))
            (skip-idx (list "discard" skip-idx))
            (t (if play (list "play" (car play) (cdr play)) (make-discard-action state p 7)))))
        
        ;; Normal L7 logic
        (if play
            (if (or (and (> opp-hoard-val 20) (not (player-has-played-to-stack p)))
                    (should-stop-at-3-p p)) 
                (if (and (player-has-played-to-stack p) (should-stop-at-3-p p))
                    (list "skip")
                    ;; L4 Hoarder detected! (Threat > 20 means huge hand or very close)
                    ;; L7 aggressively uses 8s to steal their hoarded cards! Or 10s if stack is vulnerable.
                    (let ((eight-idx (position "EIGHT" (player-hand p) :key #'card-rank :test #'string=))
                          (ten-idx (position "TEN" (player-hand p) :key #'card-rank :test #'string=))
                          (seven-idx (position-if (lambda (c) (and (string= (card-rank c) "SEVEN") (valid-seven-p state c))) (player-hand p))))
                      (cond
                        (eight-idx (list "discard" eight-idx)) ; Steal from hand
                        ((and ten-idx (some (lambda (p2) (and (not (string= (player-id p2) (player-id p))) (top-four-in-order-p (player-stack p2)))) (game-players state)))
                         (list "discard" ten-idx))     ; Steal from stack
                        ((and seven-idx (> (best-seven-giveaway-score (player-hand p) opp) 10))
                         (list "discard" seven-idx))           ; Ruin stack
                        (t (if (should-stop-at-3-p p)
                               (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 7))
                               (list "play" (car play) (cdr play)))))))
                
                ;; Counter-meta: if no immediate threat, L7 plays greedy (like L1) to rush the win 
                ;; while L4s are busy sandbagging.
                (list "play" (car play) (cdr play)))
            
            ;; No play available
            (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 7))))))


(defun cpu-level-8-turn (state p)
  ;; L8: Information Tracker / Chameleon.
  ;; Masks archetype by avoiding hoarding if threatened. Uses perfect timing.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-threat-opp state p)))
    (if play
        (if (and opp (> (length (player-hand p)) 4) (> (opp-threat opp (player-joker-val opp)) 15))
            ;; Chameleon: play valid cards immediately to reduce hand size and mask hoarding
            (list "play" (car play) (cdr play))
            ;; Otherwise, play normally but track carefully
            (list "play" (car play) (cdr play)))
        (if (player-has-played-to-stack p)
            (list "skip")
            (make-discard-action state p 8)))))

(defun cpu-level-9-turn (state p)
  ;; L9: Meta-Manipulator.
  ;; Discards high-value false signals, uses Jokers to pollute hand if playing defensively.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p)))
         (opp (get-highest-threat-opp state p)))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p)
            (list "skip")
            (make-discard-action state p 9)))))

(defun cpu-level-10-turn (state p)
  ;; L10: Nash Approximator.
  ;; flawless execution, optimal risk management.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p))))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p)
            (list "skip")
            (make-discard-action state p 10)))))

(defun apply-queen-resolution (state p effect json)
  (let* ((cards (cdr (assoc :cards effect)))
         (num-cards (length cards))
         (keep-count (min (or (cdr (assoc :keep-count effect)) 1) num-cards))
         (raw-keep (cdr (assoc :keep-indices json)))
         (raw-put-back (cdr (assoc :put-back-indices json))))
    ;; Backward-compatible fallback for legacy keepIdx / order payloads
    (when (and (null raw-keep) (assoc :keep-idx json))
      (let* ((legacy-keep (cdr (assoc :keep-idx json)))
             (order (cdr (assoc :order json)))
             (rest (loop for i from 0 below num-cards unless (eql i legacy-keep) collect i)))
        (setf raw-keep (list legacy-keep))
        (setf raw-put-back (if (and (= (length rest) 2) (equal order 1))
                               (list (second rest) (first rest))
                               rest))))
    (let ((keep-indices nil))
      (dolist (idx raw-keep)
        (when (and (integerp idx) (>= idx 0) (< idx num-cards)
                   (not (member idx keep-indices))
                   (< (length keep-indices) keep-count))
          (push idx keep-indices)))
      (setf keep-indices (nreverse keep-indices))
      (loop for i from 0 below num-cards
            while (< (length keep-indices) keep-count)
            unless (member i keep-indices)
            do (setf keep-indices (append keep-indices (list i))))
      (let* ((remaining (loop for i from 0 below num-cards
                              unless (member i keep-indices)
                              collect i))
             (put-back-indices nil))
        (dolist (idx raw-put-back)
          (when (and (integerp idx) (member idx remaining)
                     (not (member idx put-back-indices)))
            (push idx put-back-indices)))
        (setf put-back-indices (nreverse put-back-indices))
        (dolist (idx remaining)
          (unless (member idx put-back-indices)
            (setf put-back-indices (append put-back-indices (list idx)))))
        (dolist (idx keep-indices)
          (let ((c (nth idx cards)))
            (when c (push c (player-hand p)))))
        (dolist (idx (reverse put-back-indices))
          (let ((c (nth idx cards)))
            (when c (push c (game-deck state)))))
        (setf (game-message state)
              (format nil "~A used Fortune Seer (kept ~A, put back ~A)!"
                      (player-name p) (length keep-indices) (length put-back-indices)))))))

(defun resolve-cpu-effect (state p)
  (let ((effect (game-effect-state state)))
    (when (and effect (string= (cdr (assoc :player effect)) (player-id p)))
      (handler-case
          (let* ((etype (cdr (assoc :type effect)))
                 (lvl (player-k-level p))
                 (payload-str (build-effect-payload etype p state lvl))
                 (json (decode-json-from-string payload-str)))
            ;; Simulate the resolve-effect logic
            (cond
              ((string= etype "SEVEN")
               (let* ((target-id (cdr (assoc :target-id json)))
                      (card-idx (cdr (assoc :card-idx json)))
                      (target-p (find target-id (game-players state) :key #'player-id :test #'string=))
                      (c2 (when card-idx (nth card-idx (player-hand p)))))
                 (when (and target-p c2)
                   (if (or (string= (card-rank c2) "ACE") (string= (card-rank c2) "JOKER"))
                       (setf (game-message state) (format nil "~A tried to give an Ace/Joker but failed!" (player-name p)))
                       (progn
                         (setf (player-hand p) (remove c2 (player-hand p) :count 1 :test #'eq))
                         (push c2 (player-stack target-p))
                         (setf (game-message state) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c2))))))))
              ((string= etype "EIGHT")
               (let* ((target-id (cdr (assoc :target-id json)))
                      (target-p (find target-id (game-players state) :key #'player-id :test #'string=))
                      (choice (cdr (assoc :choice json))))
                 (when target-p
                   (cond
                     ((string= choice "HAND")
                      (let ((h (player-hand target-p)))
                        (when h
                          (let ((c2 (nth (random (length h)) h)))
                            (setf (player-hand target-p) (remove c2 h :count 1 :test #'eq))
                            (push c2 (player-hand p))
                            (setf (game-message state) (format nil "~A stole a card from ~A's hand!" (player-name p) (player-name target-p)))))))
                     ((string= choice "STACK")
                      (if (> (length (player-stack target-p)) 1)
                          (let ((c2 (pop (player-stack target-p))))
                            (when c2
                              (push c2 (player-hand p))
                              (setf (game-message state) (format nil "~A stole from ~A's stack!" (player-name p) (player-name target-p)))))
                          (setf (game-message state) (format nil "~A couldn't take the last card from ~A's stack!" (player-name p) (player-name target-p)))))
                     ((string= choice "DISCARD")
                      (let ((c2 (pop (player-discard target-p))))
                        (when c2
                          (push c2 (player-hand p))
                          (setf (game-message state) (format nil "~A stole from ~A's discard!" (player-name p) (player-name target-p))))))))))
              ((string= etype "TEN")
               (let* ((target-id (cdr (assoc :target-id json)))
                      (target-p (find target-id (game-players state) :key #'player-id :test #'string=))
                      (choice (cdr (assoc :choice json))))
                 (when target-p
                   (when (and (string= choice "STACK") (top-four-in-order-p (player-stack target-p)))
                     (dotimes (i 3)
                       (let ((c2 (pop (player-stack target-p))))
                         (when c2 (push c2 (player-hand p)))))
                     (setf (game-message state) (format nil "~A took 3 cards from ~A's stack!" (player-name p) (player-name target-p)))))))
              ((string= etype "QUEEN")
               (apply-queen-resolution state p effect json))
              ((string= etype "JOKER")
               (let* ((choice (cdr (assoc :choice json)))
                      (card-idx-1 (cdr (assoc :card-idx-1 json))))
                 (cond
                   ((string= choice "HAND")
                    (let* ((d (player-discard p))
                           (c2 (when card-idx-1 (nth card-idx-1 d))))
                      (when c2
                        (setf (player-discard p) (remove c2 d :count 1 :test #'eq))
                        (push c2 (player-hand p))
                        (setf (game-message state) (format nil "~A returned a discard to hand." (player-name p)))))))))))
        (error (e)
          (format *error-output* "~&CPU effect resolution error (~A): ~A~%" (player-name p) e)))
      (setf (game-effect-state state) nil)
      (when (eq p (nth (game-current-player-idx state) (game-players state)))
        (advance-turn state))
      (save-history))))

(defun process-cpu-action (state p action-data)
  (let ((type (car action-data)))
    (cond
      ((string= type "skip")
       (setf (game-message state) (format nil "~A skipped their turn." (player-name p)))
       (advance-turn state)
       (save-history))
      ((string= type "play")
       (let ((idx (cadr action-data))
             (jval (caddr action-data))
             (hand (player-hand p)))
         (let ((c (nth idx hand)))
           (setf (player-hand p) (append (subseq hand 0 idx) (subseq hand (1+ idx))))
           (push c (player-stack p))
           (when (string= (card-rank c) "JOKER")
             (setf (player-joker-val p) jval))
           (setf (player-has-played-to-stack p) t)
           (setf (game-message state) (format nil "~A played ~A." (player-name p) (card-rank c)))
           (when (string= (card-rank c) "ACE")
             (setf (game-over state) t)
             (setf (game-message state) (format nil "~A Wins!" (player-name p))))
           (save-history))))
      ((string= type "discard")
       (if (or (player-has-played-to-stack p) (player-has-discarded p))
           (when (eq p (nth (game-current-player-idx state) (game-players state)))
             (setf (game-message state) (format nil "~A skipped their turn." (player-name p)))
             (advance-turn state)
             (save-history))
           (let* ((idx (cadr action-data))
                  (hand (player-hand p))
                  (c (when (and (integerp idx) (>= idx 0) (< idx (length hand)))
                       (nth idx hand))))
             (if (null c)
                 (when (eq p (nth (game-current-player-idx state) (game-players state)))
                   (setf (game-message state) (format nil "~A skipped their turn." (player-name p)))
                   (advance-turn state)
                   (save-history))
                 (progn
                   (setf (player-has-discarded p) t)
                   (handle-discard state p c)
                   (save-history)
                   ;; If the discard caused an effect (e.g. 7, 8, Q), resolve it immediately since AI can't click buttons
                   (resolve-cpu-effect state p)))))))))

(defun process-one-cpu-step ()
  (when (and *game-state* (not (game-over *game-state*)))
    (let ((effect (game-effect-state *game-state*)))
      (when effect
        (let* ((owner-id (cdr (assoc :player effect)))
               (owner (find owner-id (game-players *game-state*) :key #'player-id :test #'string=)))
          (cond
            ((and owner (player-is-pc owner))
             (return-from process-one-cpu-step nil))
            (owner
             (resolve-cpu-effect *game-state* owner)
             (return-from process-one-cpu-step nil))
            (t
             (setf (game-effect-state *game-state*) nil))))))
    (let* ((idx (game-current-player-idx *game-state*))
           (p (nth idx (game-players *game-state*))))
      (when (and p (not (player-is-pc p)))
        (cond
          ((player-has-discarded p)
           (advance-turn *game-state*)
           (save-history))
          ((not (player-has-drawn p))
           (let ((c (draw-card-from-deck *game-state*)))
             (when c
               (push c (player-hand p))))
           (setf (player-has-drawn p) t)
           (setf (game-message *game-state*) (format nil "~A drew a card." (player-name p)))
           (save-history))
          (t
           (let* ((lvl (player-k-level p))
                  (action (if (null (player-hand p))
                              (list "skip")
                              (cond
                                ((= lvl 0) (cpu-level-0-turn *game-state* p))
                                ((= lvl 1) (cpu-level-1-turn *game-state* p))
                                ((= lvl 2) (cpu-level-2-turn *game-state* p))
                                ((= lvl 3) (cpu-level-3-turn *game-state* p))
                                ((= lvl 4) (cpu-level-4-turn *game-state* p))
                                ((= lvl 5) (cpu-level-5-turn *game-state* p))
                                ((= lvl 6) (cpu-level-6-turn *game-state* p))
                                ((= lvl 7) (cpu-level-7-turn *game-state* p))
                                ((= lvl 8) (cpu-level-8-turn *game-state* p))
                                ((= lvl 9) (cpu-level-9-turn *game-state* p))
                                (t         (cpu-level-10-turn *game-state* p))))))
             (process-cpu-action *game-state* p action))))))))

(define-easy-handler (api-sync-client :uri "/api/sync-client") (client speed)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-cpu-turn :uri "/api/cpu-turn") (expectedmove client speed)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (bt:with-lock-held (*game-lock*)
    (let ((exp-move (when (and expectedmove (> (length expectedmove) 0))
                      (ignore-errors (parse-integer expectedmove :junk-allowed nil)))))
      (cond
        ((or (null client) (= (length client) 0) (null exp-move))
         (encode-json-to-string '((:status . "ignored") (:reason . "missing-params"))))
        ((or (null *game-state*) (game-over *game-state*))
         (encode-json-to-string '((:status . "ignored") (:reason . "no-active-game"))))
        ((and *active-client-id* (not (string= client *active-client-id*)))
         (encode-json-to-string '((:status . "ignored") (:reason . "inactive-client"))))
        ((/= exp-move (game-move-count *game-state*))
         (encode-json-to-string '((:status . "ignored") (:reason . "stale-move"))))
        (t
         (register-active-client client speed)
         (let ((elapsed-sec (/ (- (get-internal-real-time) *last-step-internal-time*)
                               (float internal-time-units-per-second 1.0d0))))
           (if (< elapsed-sec (* 0.85d0 *server-game-speed*))
               (let ((remaining-ms (max 20 (round (* 1000.0d0 (- *server-game-speed* elapsed-sec))))))
                 (encode-json-to-string `((:status . "throttled") (:remaining-ms . ,remaining-ms))))
               (progn
                 (process-one-cpu-step)
                 (encode-json-to-string '((:status . "ok")))))))))))

(define-easy-handler (api-state :uri "/api/state") ()
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (bt:with-lock-held (*game-lock*)
    (if *game-state*
        (encode-json-to-string *game-state*)
        (encode-json-to-string '((:status . "no-game"))))))

(define-easy-handler (api-draw :uri "/api/draw") (player client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (when *game-state*
      (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
        (when (and p (not (player-has-drawn p)))
          (let ((c (draw-card-from-deck *game-state*)))
            (when c
              (push c (player-hand p))
              (setf (player-has-drawn p) t)
              (setf (game-message *game-state*) (format nil "~A drew a card." (player-name p)))
              (save-history))))))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-play :uri "/api/play") (player cardIdx jokerval client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (when *game-state*
      (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
        (when p
          (if (player-has-discarded p)
              (setf (game-message *game-state*) "Cannot play to stack after discarding!")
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
                            (setf (player-has-played-to-stack p) t)
                            (setf (game-message *game-state*) (format nil "~A played ~A to stack." (player-name p) (card-rank c)))
                            (when (string= (card-rank c) "ACE")
                              (setf (game-over *game-state*) t)
                              (setf (game-message *game-state*) (format nil "~A Wins!" (player-name p))))
                            (save-history)))))))))))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-skip :uri "/api/skip") (player client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (when *game-state*
      (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
        (when p
          (setf (game-message *game-state*) (format nil "~A skipped their turn." (player-name p)))
          (advance-turn *game-state*)
          (save-history))))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-discard :uri "/api/discard") (player cardIdx client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (when *game-state*
      (let ((p (find player (game-players *game-state*) :key #'player-id :test #'string=)))
        (when p
          (if (player-has-played-to-stack p)
              (setf (game-message *game-state*) "Cannot discard after playing to stack!")
              (let* ((idx (parse-integer cardIdx))
                     (hand (player-hand p))
                     (c (nth idx hand)))
                (setf (player-has-discarded p) t)
                (handle-discard *game-state* p c)
                (save-history))))))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-resolve-effect :uri "/api/resolve-effect") (client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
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
                 (if (or (string= (card-rank c) "ACE") (string= (card-rank c) "JOKER"))
                     (progn
                       (setf (game-message *game-state*) "Cannot give an Ace or Joker with a 7!")
                       (return-from api-resolve-effect (encode-json-to-string '((:status . "error") (:message . "Cannot give an Ace or Joker with a 7!")))))
                     (progn
                       (setf (player-hand p) (remove c (player-hand p) :count 1 :test #'eq))
                       (push c (player-stack target-p))
                       (setf (game-message *game-state*) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c))))))))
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
                    (if (> (length (player-stack target-p)) 1)
                        (let ((c (pop (player-stack target-p))))
                          (when c
                            (push c (player-hand p))
                            (setf (game-message *game-state*) (format nil "~A stole from ~A's stack!" (player-name p) (player-name target-p)))))
                        (setf (game-message *game-state*) (format nil "~A couldn't take the last card from ~A's stack!" (player-name p) (player-name target-p)))))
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
                 (when (and (string= choice "STACK") (top-four-in-order-p (player-stack target-p)))
                   (dotimes (i 3)
                     (let ((c (pop (player-stack target-p))))
                       (when c (push c (player-hand p)))))
                   (setf (game-message *game-state*) (format nil "~A took 3 cards from ~A's stack!" (player-name p) (player-name target-p)))))))
            ((string= type "QUEEN")
             (apply-queen-resolution *game-state* p (game-effect-state *game-state*) json))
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
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (root-route :uri "/") ()
  (setf (header-out :cache-control) "no-store")
  (handle-static-file (merge-pathnames "public/index.html" *default-pathname-defaults*)))

(define-easy-handler (api-history :uri "/api/history") ()
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (bt:with-lock-held (*game-lock*)
    (format nil "[~{~A~^,~}]" (coerce *game-history* 'list))))

(define-easy-handler (api-start :uri "/api/start") (playerName cpuCount cpuLevels client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (let* ((name (if (and playerName (> (length playerName) 0)) playerName "Player 1"))
           (cpus (if cpuCount (parse-integer cpuCount :junk-allowed t) 2))
           (levels (when (and cpuLevels (> (length cpuLevels) 0))
                     (loop for start = 0 then (1+ pos)
                           for pos = (position #\, cpuLevels :start start)
                           for part = (subseq cpuLevels start pos)
                           for n = (parse-integer part :junk-allowed t)
                           when n collect n
                           while pos))))
      (init-game name (or cpus 2) levels)
      (encode-json-to-string '((:status . "ok"))))))

(define-easy-handler (api-rematch :uri "/api/rematch") (keepLevels client speed)
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (register-active-client client speed)
    (if *game-state*
        (let* ((players (game-players *game-state*))
               (human (find-if #'player-is-pc players))
               (cpus (remove-if #'player-is-pc players))
               (name (if human (player-name human) "Player 1"))
               (cpu-count (length cpus))
               (preserve (and keepLevels (string-equal keepLevels "true")))
               (cpu-levels (when preserve (mapcar #'player-k-level cpus))))
          (init-game name cpu-count cpu-levels))
        (init-game "Player 1" 2))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-quit :uri "/api/quit") ()
  (setf (content-type*) "application/json")
  (bt:with-lock-held (*game-lock*)
    (setf *game-state* nil)
    (setf *game-history* (make-array 0 :adjustable t :fill-pointer 0))
    (encode-json-to-string '((:status . "ok")))))

(define-easy-handler (api-reload :uri "/api/reload") ()
  (setf (content-type*) "application/json")
  (load "server.lisp")
  (encode-json-to-string '((:status . "reloaded"))))

;;; --- Server Control ---
(defvar *server* nil)
(defun parse-port-env (&optional (default 8080))
  (let ((port-str (uiop:getenv "PORT")))
    (or (and port-str (> (length port-str) 0)
             (ignore-errors (parse-integer port-str :junk-allowed nil)))
        default)))

(defun start-server (&optional port)
  (let ((listen-port (or port (parse-port-env 8080))))
    (setf *random-state* (make-random-state t))
    (when *server* (stop *server*))
    (setf *server* (make-instance 'easy-acceptor
                                  :address "0.0.0.0"
                                  :port listen-port
                                  :document-root #P"public/"))
    (start *server*)
    (format t "Server started on 0.0.0.0:~A~%" listen-port)
    (force-output)))


