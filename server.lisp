(eval-when (:compile-toplevel :load-toplevel :execute)
  (ql:quickload :hunchentoot)
  (ql:quickload :cl-json)
  (ql:quickload :alexandria)
  (ql:quickload :bordeaux-threads))

(defpackage :aces-game
  (:use :cl :hunchentoot :cl-json :alexandria))

(in-package :aces-game)

;;; --- Game Models ---

(defclass card ()
  ((suit :initarg :suit :accessor card-suit)
   (rank :initarg :rank :accessor card-rank)
   (joker-as :initarg :joker-as :initform nil :accessor card-joker-as)))

(defun make-card (suit rank &optional joker-as)
  (make-instance 'card :suit suit :rank rank :joker-as joker-as))

(defun clone-card (c)
  (when c
    (make-card (card-suit c) (card-rank c) (card-joker-as c))))

(defun reset-card-joker (c)
  (when c
    (setf (card-joker-as c) nil))
  c)

(defun effective-card-rank (c &optional fallback-joker-val)
  (when c
    (if (string= (card-rank c) "JOKER")
        (or (card-joker-as c) fallback-joker-val)
        (card-rank c))))

(defun sync-player-top-joker-val (p)
  (let ((top (first (player-stack p))))
    (setf (player-joker-val p)
          (if (and top (string= (card-rank top) "JOKER"))
              (card-joker-as top)
              nil))))

(defclass player ()
  ((id :initarg :id :accessor player-id)
   (name :initarg :name :accessor player-name)
   (is-pc :initarg :is-pc :accessor player-is-pc)
   (browser-id :initarg :browser-id :initform nil :accessor player-browser-id)
   (last-seen :initarg :last-seen :initform (get-universal-time) :accessor player-last-seen)
   (hand :initform nil :accessor player-hand)
   (stack :initform nil :accessor player-stack)
   (discard-pile :initform nil :accessor player-discard)
   (joker-val :initform nil :accessor player-joker-val)
   (has-drawn :initform nil :accessor player-has-drawn)
   (has-played-to-stack :initform nil :accessor player-has-played-to-stack)
   (has-discarded :initform nil :accessor player-has-discarded)
   (k-level :initarg :k-level :initform 0 :accessor player-k-level)))

(defclass lobby-member ()
  ((id :initarg :id :accessor lobby-member-id)
   (name :initarg :name :accessor lobby-member-name)
   (browser-id :initarg :browser-id :accessor lobby-member-browser-id)
   (active-game-id :initarg :active-game-id :initform nil :accessor lobby-member-active-game-id)
   (last-seen :initarg :last-seen :initform (get-universal-time) :accessor lobby-member-last-seen)))

(defclass game-offer ()
  ((id :initarg :id :accessor offer-id)
   (creator-id :initarg :creator-id :accessor offer-creator-id)
   (human-seats :initarg :human-seats :accessor offer-human-seats)
   (joined-ids :initarg :joined-ids :initform nil :accessor offer-joined-ids)
   (cpu-count :initarg :cpu-count :initform 2 :accessor offer-cpu-count)
   (cpu-speed :initarg :cpu-speed :initform 1.0d0 :accessor offer-cpu-speed)
   (cpu-levels :initarg :cpu-levels :initform nil :accessor offer-cpu-levels)
   (cpu-avg-level :initarg :cpu-avg-level :initform nil :accessor offer-cpu-avg-level)
   (target-ids :initarg :target-ids :initform nil :accessor offer-target-ids)
   (created-at :initarg :created-at :initform (get-universal-time) :accessor offer-created-at)))

(defclass game-state ()
  ((id :initarg :id :initform "game_1" :accessor game-id)
   (speed :initarg :speed :initform 1.0d0 :accessor game-speed)
   (cpu-avg-level :initarg :cpu-avg-level :initform nil :accessor game-cpu-avg-level)
   (last-step-time :initform (get-internal-real-time) :accessor game-last-step-time)
   (history :initform (make-array 0 :adjustable t :fill-pointer 0) :accessor game-history)
   (created-at :initarg :created-at :initform (get-universal-time) :accessor game-created-at)
   (players :initform nil :accessor game-players)
   (draw-pile :initform nil :accessor game-deck)
   (discard-pile :initform nil :accessor game-discard)
   (current-player-idx :initform 0 :accessor game-current-player-idx)
   (game-message :initform "Welcome to Ace's!" :accessor game-message)
   (game-over :initform nil :accessor game-over)
   (phase :initform "MENU" :accessor game-phase)
   (turn-dir :initform 1 :accessor game-turn-dir)
   (effect-state :initform nil :accessor game-effect-state)
   (indicator-card :initform nil :accessor game-indicator-card)
   (move-count :initform 0 :accessor game-move-count)
   (state-version :initform 1 :accessor game-state-version)))

(defun bump-state-version (state)
  (when state
    (incf (game-state-version state))))

;;; --- JSON Encoding Rules ---
;; Tell cl-json how to encode our CLOS objects
(defmethod encode-json ((obj card) &optional (stream *json-output*))
  (with-object (stream)
    (encode-object-member "suit" (card-suit obj) stream)
    (encode-object-member "rank" (card-rank obj) stream)
    (when (card-joker-as obj)
      (encode-object-member "jokerAs" (card-joker-as obj) stream))))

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

;;; --- Game Logic & Multi-Game Registry ---
(defvar *games* (make-hash-table :test #'equal))
(defvar *next-game-id* 1)
(defvar *game-offers* nil)
(defvar *next-offer-id* 1)
(defvar *game-state* nil) ; legacy convenience pointer to most recently created game
(defvar *lobby-players* nil)
(defvar *next-human-id* 1)
(defvar *lobby-version* 1)
(defvar *cpu-timer-thread* nil)
(defvar *cpu-timer-generation* 0)
(defvar *game-lock* (bt:make-lock "aces-game-lock"))
(setf *random-state* (make-random-state t))

(defconstant +max-lobby-players+ 32)
(defconstant +max-human-seats+ 6)
(defconstant +min-cpu-count+ 0)
(defconstant +max-cpu-count+ 5)
(defconstant +min-cpu-level+ 0)
(defconstant +max-cpu-level+ 10)
(defconstant +online-timeout-seconds+ 15)
(defconstant +finished-game-ttl-seconds+ 600)

(defun trim-string (str)
  (if (stringp str)
      (string-trim '(#\Space #\Tab #\Newline #\Return) str)
      ""))

(defun non-empty-string-p (str)
  (and (stringp str) (> (length (trim-string str)) 0)))

(defun split-comma-list (str)
  (when (non-empty-string-p str)
    (loop for start = 0 then (1+ pos)
          for pos = (position #\, str :start start)
          for part = (trim-string (subseq str start pos))
          when (> (length part) 0) collect part
          while pos)))

(defun parse-speed-seconds (speed-str)
  (cond
    ((realp speed-str)
     (max 0.1d0 (min 10.0d0 (float speed-str 1.0d0))))
    ((and speed-str (stringp speed-str) (> (length (trim-string speed-str)) 0))
     (let ((*read-eval* nil))
       (ignore-errors
         (let ((val (read-from-string (trim-string speed-str))))
           (when (realp val)
             (max 0.1d0 (min 10.0d0 (float val 1.0d0))))))))))

(defun parse-int-clamped (val min-v max-v default)
  (let ((parsed (cond
                  ((integerp val) val)
                  ((non-empty-string-p val)
                   (ignore-errors (parse-integer (trim-string val) :junk-allowed t)))
                  (t nil))))
    (if parsed
        (max min-v (min max-v parsed))
        default)))

(defun clamp-cpu-level (n)
  (max +min-cpu-level+ (min +max-cpu-level+ n)))

(defun parse-cpu-levels-param (cpu-levels-str &optional max-count)
  (when (non-empty-string-p cpu-levels-str)
    (let ((parsed (loop for part in (split-comma-list cpu-levels-str)
                        for n = (ignore-errors (parse-integer part :junk-allowed t))
                        when n collect (clamp-cpu-level n))))
      (when parsed
        (if (and max-count (> max-count 0) (> (length parsed) max-count))
            (subseq parsed 0 max-count)
            parsed)))))

(defun parse-avg-level (val-str)
  (let ((raw (cond
               ((realp val-str) (float val-str 1.0d0))
               ((and val-str (stringp val-str) (> (length (trim-string val-str)) 0))
                (let ((*read-eval* nil))
                  (ignore-errors
                    (let ((val (read-from-string (trim-string val-str))))
                      (when (realp val)
                        (float val 1.0d0))))))
               (t nil))))
    (when raw
      (let ((clamped (max (float +min-cpu-level+ 1.0d0)
                          (min (float +max-cpu-level+ 1.0d0) raw))))
        (float (/ (round (* clamped 10.0d0)) 10.0d0) 1.0d0)))))

(defun format-avg-level (avg)
  (let* ((rounded (/ (round (* (float avg 1.0d0) 10.0d0)) 10.0d0))
         (as-int (floor rounded)))
    (if (= rounded as-int)
        (format nil "~D" as-int)
        (format nil "~,1F" (float rounded 1.0d0)))))

(defun format-cpu-level-note (cpus cpu-levels cpu-avg-level)
  (cond
    ((<= cpus 0) "")
    (cpu-levels
     (let ((first-lvl (first cpu-levels)))
       (if (and (> (length cpu-levels) 1)
                (every (lambda (l) (= l first-lvl)) cpu-levels))
           (format nil ", All L~D" first-lvl)
           (format nil ", ~{L~D~^/~}" cpu-levels))))
    (cpu-avg-level
     (format nil ", Avg L~A" (format-avg-level cpu-avg-level)))
    (t "")))

(defun generate-cpu-levels-for-average (count avg)
  (when (<= count 0)
    (return-from generate-cpu-levels-for-average nil))
  (let ((clamped-avg (max (float +min-cpu-level+ 1.0d0)
                          (min (float +max-cpu-level+ 1.0d0) (float avg 1.0d0)))))
    (when (= count 1)
      (return-from generate-cpu-levels-for-average
        (list (clamp-cpu-level (floor (+ clamped-avg 0.5d0))))))
    (let* ((target-sum (max (* count +min-cpu-level+)
                            (min (* count +max-cpu-level+)
                                 (floor (+ (* clamped-avg count) 0.5d0)))))
           (spread 3)
           (low (max +min-cpu-level+ (- (floor clamped-avg) spread)))
           (high (min +max-cpu-level+ (+ (ceiling clamped-avg) spread)))
           (range (1+ (- high low)))
           (lvls (make-array count))
           (cur-sum 0))
      (dotimes (i count)
        (let ((v (+ low (random range))))
          (setf (aref lvls i) v)
          (incf cur-sum v)))
      (loop while (< cur-sum target-sum) do
        (let ((cands (or (loop for i from 0 below count
                               when (< (aref lvls i) high) collect i)
                         (loop for i from 0 below count
                               when (< (aref lvls i) +max-cpu-level+) collect i))))
          (when (null cands) (return))
          (let ((idx (nth (random (length cands)) cands)))
            (incf (aref lvls idx))
            (incf cur-sum))))
      (loop while (> cur-sum target-sum) do
        (let ((cands (or (loop for i from 0 below count
                               when (> (aref lvls i) low) collect i)
                         (loop for i from 0 below count
                               when (> (aref lvls i) +min-cpu-level+) collect i))))
          (when (null cands) (return))
          (let ((idx (nth (random (length cands)) cands)))
            (decf (aref lvls idx))
            (decf cur-sum))))
      (alexandria:shuffle (coerce lvls 'list)))))

(defun is-online-p (last-seen)
  (and (numberp last-seen)
       (<= (- (get-universal-time) last-seen) +online-timeout-seconds+)))

(defun find-lobby-member-by-browser (browser-id)
  (when (non-empty-string-p browser-id)
    (find (trim-string browser-id) *lobby-players* :key #'lobby-member-browser-id :test #'string=)))

(defun find-lobby-member-by-id (member-id)
  (when (non-empty-string-p member-id)
    (find (trim-string member-id) *lobby-players* :key #'lobby-member-id :test #'string=)))

(defun find-lobby-member-by-name (name)
  (when (non-empty-string-p name)
    (find (trim-string name) *lobby-players* :key #'lobby-member-name :test #'string-equal)))

(defun find-offer-by-id (offer-id)
  (let ((oid (cond
               ((integerp offer-id) offer-id)
               ((non-empty-string-p offer-id)
                (ignore-errors (parse-integer (trim-string offer-id) :junk-allowed nil)))
               (t nil))))
    (when oid
      (find oid *game-offers* :key #'offer-id :test #'=))))

(defun member-busy-game (member)
  (when member
    (let ((gid (lobby-member-active-game-id member)))
      (when (non-empty-string-p gid)
        (let ((g (gethash gid *games*)))
          (when (and g (not (game-over g)))
            g))))))

(defun clear-stale-active-game-ref (member)
  (when member
    (let ((gid (lobby-member-active-game-id member)))
      (when (and (non-empty-string-p gid) (null (gethash gid *games*)))
        (setf (lobby-member-active-game-id member) nil)))))

(defun remove-member-from-all-offers (member-id)
  (when (non-empty-string-p member-id)
    (let ((before-count (length *game-offers*))
          (changed nil))
      (setf *game-offers*
            (remove-if (lambda (o) (string= (offer-creator-id o) member-id)) *game-offers*))
      (when (/= before-count (length *game-offers*))
        (setf changed t))
      (dolist (o *game-offers*)
        (when (member member-id (offer-joined-ids o) :test #'string=)
          (setf (offer-joined-ids o) (remove member-id (offer-joined-ids o) :test #'string=))
          (setf changed t)))
      (when changed
        (incf *lobby-version*)))))

(defun valid-offer-joined-members (offer)
  (loop for mid in (offer-joined-ids offer)
        for m = (find-lobby-member-by-id mid)
        when (and m (null (member-busy-game m)))
        collect m))

(defun touch-browser-presence (browser-id)
  (when (non-empty-string-p browser-id)
    (let* ((bid (trim-string browser-id))
           (now (get-universal-time))
           (lm (find-lobby-member-by-browser bid))
           (should-scan-games (or (null lm)
                                  (>= (- now (lobby-member-last-seen lm)) 2))))
      (when lm
        (setf (lobby-member-last-seen lm) now))
      (when should-scan-games
        (maphash (lambda (gid game)
                   (declare (ignore gid))
                   (let ((gp (find bid (game-players game)
                                   :key #'player-browser-id
                                   :test (lambda (a b) (and a b (string= a b))))))
                     (when gp
                       (setf (player-last-seen gp) now))))
                 *games*)))))

(defun resolve-viewed-game (browser-id &optional requested-game-id)
  (if (non-empty-string-p requested-game-id)
      (gethash (trim-string requested-game-id) *games*)
      (let ((me (find-lobby-member-by-browser browser-id)))
        (when me
          (clear-stale-active-game-ref me)
          (let ((gid (lobby-member-active-game-id me)))
            (when (non-empty-string-p gid)
              (gethash gid *games*)))))))

(defun viewer-player-id-in-game (game browser-id)
  (when (and game (non-empty-string-p browser-id))
    (let* ((bid (trim-string browser-id))
           (p (find bid (game-players game)
                    :key #'player-browser-id
                    :test (lambda (a b) (and a b (string= a b))))))
      (when p (player-id p)))))

(defun upsert-lobby-member (raw-name raw-browser-id)
  (let* ((name (trim-string raw-name))
         (bid (trim-string raw-browser-id)))
    (when (> (length name) 24)
      (setf name (subseq name 0 24)))
    (cond
      ((= (length bid) 0)
       (values nil "Missing browser identity."))
      ((= (length name) 0)
       (values nil "Please enter a player name."))
      (t
       (let ((existing-name-owner (find-lobby-member-by-name name))
             (existing-member (find-lobby-member-by-browser bid)))
         (when (and existing-name-owner (not (eq existing-name-owner existing-member)))
           (return-from upsert-lobby-member (values nil "Name already taken in lobby.")))
         (if existing-member
             (progn
               (setf (lobby-member-name existing-member) name)
               (setf (lobby-member-last-seen existing-member) (get-universal-time))
               (let ((gid (lobby-member-active-game-id existing-member)))
                 (when (non-empty-string-p gid)
                   (let ((g (gethash gid *games*)))
                     (when g
                       (let ((gp (find bid (game-players g)
                                       :key #'player-browser-id
                                       :test (lambda (a b) (and a b (string= a b))))))
                         (when gp
                           (setf (player-name gp) name)))))))
               (incf *lobby-version*)
               (values existing-member nil))
             (if (>= (length *lobby-players*) +max-lobby-players+)
                 (values nil (format nil "Lobby is full (max ~A players)." +max-lobby-players+))
                 (let* ((pid (format nil "p~A" *next-human-id*))
                        (member (make-instance 'lobby-member
                                               :id pid
                                               :name name
                                               :browser-id bid
                                               :last-seen (get-universal-time))))
                   (incf *next-human-id*)
                   (setf *lobby-players* (append *lobby-players* (list member)))
                   (incf *lobby-version*)
                   (values member nil)))))))))

(defun json-bool (val)
  (if val t nil))

(defun json-array-or-empty (lst)
  (if lst lst #()))

(defun capture-player-snapshot (p)
  (list :id (player-id p)
        :name (player-name p)
        :is-pc (player-is-pc p)
        :browser-id (player-browser-id p)
        :last-seen (player-last-seen p)
        :hand (copy-list (player-hand p))
        :stack (mapcar #'clone-card (player-stack p))
        :discard-pile (copy-list (player-discard p))
        :joker-val (player-joker-val p)
        :has-drawn (player-has-drawn p)
        :has-played-to-stack (player-has-played-to-stack p)
        :has-discarded (player-has-discarded p)
        :k-level (player-k-level p)))

(defun capture-effect-snapshot (effect)
  (when effect
    (let ((cards-entry (assoc :cards effect)))
      (if cards-entry
          (loop for pair in effect
                collect (if (eq (car pair) :cards)
                            (cons :cards (copy-list (cdr pair)))
                            pair))
          (copy-list effect)))))

(defun capture-game-snapshot (state)
  (list :players (mapcar #'capture-player-snapshot (game-players state))
        :draw-pile-size (length (game-deck state))
        :bottom-card (game-indicator-card state)
        :discard-pile (copy-list (game-discard state))
        :current-player-idx (game-current-player-idx state)
        :game-message (game-message state)
        :game-over (game-over state)
        :phase (game-phase state)
        :turn-dir (game-turn-dir state)
        :effect-state (capture-effect-snapshot (game-effect-state state))
        :move-count (game-move-count state)))

(defun encode-player-snapshot-for-viewer (psnap viewer-id reveal-all stream &optional game-obj)
  (let* ((pid (getf psnap :id))
         (hand (getf psnap :hand))
         (stack (getf psnap :stack))
         (discard (getf psnap :discard-pile))
         (can-see-hand (or reveal-all (and viewer-id (string= pid viewer-id))))
         (live-p (when game-obj
                   (find pid (game-players game-obj) :key #'player-id :test #'string=)))
         (last-seen (if live-p (player-last-seen live-p) (getf psnap :last-seen))))
    (with-object (stream)
      (encode-object-member "id" pid stream)
      (encode-object-member "name" (getf psnap :name) stream)
      (encode-object-member "isPc" (json-bool (getf psnap :is-pc)) stream)
      (encode-object-member "handSize" (length hand) stream)
      (encode-object-member "hand" (json-array-or-empty (when can-see-hand hand)) stream)
      (encode-object-member "topStack" (first stack) stream)
      (encode-object-member "stackSize" (length stack) stream)
      (encode-object-member "stack" (json-array-or-empty stack) stream)
      (encode-object-member "discardPile" (json-array-or-empty discard) stream)
      (encode-object-member "kLevel" (getf psnap :k-level) stream)
      (encode-object-member "jokerVal" (getf psnap :joker-val) stream)
      (encode-object-member "hasDrawn" (json-bool (getf psnap :has-drawn)) stream)
      (encode-object-member "hasPlayedToStack" (json-bool (getf psnap :has-played-to-stack)) stream)
      (encode-object-member "hasDiscarded" (json-bool (getf psnap :has-discarded)) stream)
      (encode-object-member "isOnline" (json-bool (if (getf psnap :is-pc) (is-online-p last-seen) t)) stream))))

(defun encode-effect-for-viewer (effect viewer-id reveal-all stream)
  (if (null effect)
      (encode-json nil stream)
      (let* ((etype (cdr (assoc :type effect)))
             (owner (cdr (assoc :player effect)))
             (keep-count (cdr (assoc :keep-count effect)))
             (put-back-count (cdr (assoc :put-back-count effect)))
             (cards-entry (assoc :cards effect))
             (cards (when cards-entry (cdr cards-entry)))
             (can-see-cards (or reveal-all (and viewer-id owner (string= owner viewer-id)))))
        (with-object (stream)
          (encode-object-member "type" etype stream)
          (encode-object-member "player" owner stream)
          (when keep-count
            (encode-object-member "keepCount" keep-count stream))
          (when put-back-count
            (encode-object-member "putBackCount" put-back-count stream))
          (when cards-entry
            (encode-object-member "cardCount" (length cards) stream)
            (encode-object-member "cards" (json-array-or-empty (when can-see-cards cards)) stream))))))

(defun encode-offer-json (offer viewer-member stream)
  (let* ((viewer-id (when viewer-member (lobby-member-id viewer-member)))
         (viewer-busy (and viewer-member (member-busy-game viewer-member)))
         (creator (find-lobby-member-by-id (offer-creator-id offer)))
         (joined (valid-offer-joined-members offer))
         (joined-ids (mapcar #'lobby-member-id joined))
         (targets (loop for tid in (offer-target-ids offer)
                        for m = (find-lobby-member-by-id tid)
                        when m collect m))
         (is-creator (and viewer-id (string= viewer-id (offer-creator-id offer))))
         (is-joined (and viewer-id (member viewer-id joined-ids :test #'string=)))
         (is-targeted (or (null (offer-target-ids offer))
                          (and viewer-id (member viewer-id (offer-target-ids offer) :test #'string=))))
         (can-accept (and viewer-member
                          (not viewer-busy)
                          (not is-joined)
                          is-targeted))
         (can-start-now (and is-creator (>= (length joined) 2))))
    (with-object (stream)
      (encode-object-member "id" (offer-id offer) stream)
      (encode-object-member "creatorId" (offer-creator-id offer) stream)
      (encode-object-member "creatorName" (if creator (lobby-member-name creator) "Player") stream)
      (encode-object-member "humanSeats" (offer-human-seats offer) stream)
      (as-object-member ("joinedPlayers" stream)
        (with-array (stream)
          (dolist (m joined)
            (as-array-member (stream)
              (with-object (stream)
                (encode-object-member "id" (lobby-member-id m) stream)
                (encode-object-member "name" (lobby-member-name m) stream))))))
      (encode-object-member "cpuCount" (offer-cpu-count offer) stream)
      (encode-object-member "cpuSpeed" (offer-cpu-speed offer) stream)
      (encode-object-member "hasFixedLevels" (json-bool (offer-cpu-levels offer)) stream)
      (encode-object-member "cpuLevels" (json-array-or-empty (offer-cpu-levels offer)) stream)
      (encode-object-member "cpuAvgLevel" (offer-cpu-avg-level offer) stream)
      (as-object-member ("targets" stream)
        (with-array (stream)
          (dolist (m targets)
            (as-array-member (stream)
              (with-object (stream)
                (encode-object-member "id" (lobby-member-id m) stream)
                (encode-object-member "name" (lobby-member-name m) stream))))))
      (encode-object-member "isCreator" (json-bool is-creator) stream)
      (encode-object-member "isJoined" (json-bool is-joined) stream)
      (encode-object-member "canAccept" (json-bool can-accept) stream)
      (encode-object-member "canStartNow" (json-bool can-start-now) stream))))

(defun encode-active-game-summary-json (game viewer-browser-id stream)
  (let* ((players (game-players game))
         (human-players (remove-if-not #'player-is-pc players))
         (cpu-players (remove-if #'player-is-pc players))
         (cpu-count (length cpu-players))
         (cur-p (nth (game-current-player-idx game) players))
         (is-participant (not (null (viewer-player-id-in-game game viewer-browser-id)))))
    (with-object (stream)
      (encode-object-member "gameId" (game-id game) stream)
      (encode-object-member "playerNames" (json-array-or-empty (mapcar #'player-name human-players)) stream)
      (encode-object-member "humanCount" (length human-players) stream)
      (encode-object-member "cpuCount" cpu-count stream)
      (encode-object-member "cpuLevels" (json-array-or-empty (mapcar #'player-k-level cpu-players)) stream)
      (encode-object-member "cpuAvgLevel" (game-cpu-avg-level game) stream)
      (encode-object-member "gameSpeed" (game-speed game) stream)
      (encode-object-member "currentTurnName" (if cur-p (player-name cur-p) "") stream)
      (encode-object-member "moveCount" (game-move-count game) stream)
      (encode-object-member "gameOver" (json-bool (game-over game)) stream)
      (encode-object-member "isParticipant" (json-bool is-participant) stream))))

(defun list-active-games-sorted ()
  (let ((lst nil))
    (maphash (lambda (gid game)
               (declare (ignore gid))
               (unless (game-over game)
                 (push game lst)))
             *games*)
    (sort lst #'< :key #'game-created-at)))

(defun encode-lobby-json (browser-id stream)
  (let* ((me (find-lobby-member-by-browser browser-id))
         (bid (trim-string browser-id)))
    (when me
      (clear-stale-active-game-ref me))
    (let* ((my-active-gid (when (and me
                                     (non-empty-string-p (lobby-member-active-game-id me))
                                     (gethash (lobby-member-active-game-id me) *games*))
                            (lobby-member-active-game-id me)))
           (my-busy (and me (member-busy-game me)))
           (active-games (list-active-games-sorted)))
      (with-object (stream)
        (encode-object-member "version" *lobby-version* stream)
        (encode-object-member "yourLobbyId" (when me (lobby-member-id me)) stream)
        (encode-object-member "yourName" (when me (lobby-member-name me)) stream)
        (encode-object-member "yourActiveGameId" my-active-gid stream)
        (encode-object-member "isBusy" (json-bool my-busy) stream)
        (as-object-member ("players" stream)
          (with-array (stream)
            (dolist (m *lobby-players*)
              (clear-stale-active-game-ref m)
              (let ((m-busy (member-busy-game m)))
                (as-array-member (stream)
                  (with-object (stream)
                    (encode-object-member "id" (lobby-member-id m) stream)
                    (encode-object-member "name" (lobby-member-name m) stream)
                    (encode-object-member "isYou" (json-bool (and (> (length bid) 0)
                                                                  (string= bid (lobby-member-browser-id m)))) stream)
                    (encode-object-member "isOnline" (json-bool (is-online-p (lobby-member-last-seen m))) stream)
                    (encode-object-member "isBusy" (json-bool m-busy) stream)
                    (encode-object-member "activeGameId" (when m-busy (game-id m-busy)) stream)))))))
        (as-object-member ("offers" stream)
          (with-array (stream)
            (dolist (o *game-offers*)
              (as-array-member (stream)
                (encode-offer-json o me stream)))))
        (as-object-member ("activeGames" stream)
          (with-array (stream)
            (dolist (g active-games)
              (as-array-member (stream)
                (encode-active-game-summary-json g bid stream)))))))))

(defun current-lobby-sig ()
  (format nil "~D-~D" *lobby-version* (floor (get-universal-time) 5)))

(defun encode-snapshot-object-for-viewer (snap viewer-id reveal-all stream &key game-obj browser-id include-meta known-lobby-version)
  (with-object (stream)
    (as-object-member ("players" stream)
      (with-array (stream)
        (dolist (psnap (getf snap :players))
          (as-array-member (stream)
            (encode-player-snapshot-for-viewer psnap viewer-id reveal-all stream game-obj)))))
    (encode-object-member "drawPileSize" (getf snap :draw-pile-size) stream)
    (encode-object-member "bottomCard" (getf snap :bottom-card) stream)
    (encode-object-member "discardPile" (json-array-or-empty (getf snap :discard-pile)) stream)
    (encode-object-member "currentPlayerIndex" (getf snap :current-player-idx) stream)
    (encode-object-member "gameMessage" (getf snap :game-message) stream)
    (encode-object-member "gameOver" (json-bool (getf snap :game-over)) stream)
    (encode-object-member "phase" (getf snap :phase) stream)
    (encode-object-member "turnDir" (getf snap :turn-dir) stream)
    (as-object-member ("effectState" stream)
      (encode-effect-for-viewer (getf snap :effect-state) viewer-id reveal-all stream))
    (encode-object-member "moveCount" (getf snap :move-count) stream)
    (when (and include-meta game-obj)
      (let* ((human-count (count-if #'player-is-pc (game-players game-obj)))
             (cpu-count (count-if-not #'player-is-pc (game-players game-obj)))
             (lobby-sig (current-lobby-sig))
             (me (find-lobby-member-by-browser browser-id))
             (my-active-gid (when me
                              (clear-stale-active-game-ref me)
                              (when (and (non-empty-string-p (lobby-member-active-game-id me))
                                         (gethash (lobby-member-active-game-id me) *games*))
                                (lobby-member-active-game-id me)))))
        (encode-object-member "gameId" (game-id game-obj) stream)
        (encode-object-member "stateVersion" (game-state-version game-obj) stream)
        (encode-object-member "lobbyVersion" lobby-sig stream)
        (encode-object-member "gameSpeed" (game-speed game-obj) stream)
        (encode-object-member "humanCount" human-count stream)
        (encode-object-member "cpuCount" cpu-count stream)
        (encode-object-member "speedLocked" (json-bool (> human-count 1)) stream)
        (encode-object-member "yourPlayerId" viewer-id stream)
        (encode-object-member "isSpectator" (json-bool (null viewer-id)) stream)
        (as-object-member ("lobby" stream)
          (if (and (non-empty-string-p known-lobby-version)
                   (string= known-lobby-version lobby-sig))
              (with-object (stream)
                (encode-object-member "version" *lobby-version* stream)
                (encode-object-member "lobbySig" lobby-sig stream)
                (encode-object-member "yourActiveGameId" my-active-gid stream)
                (encode-object-member "stub" t stream))
              (encode-lobby-json browser-id stream)))))))

(defun encode-viewer-state-to-stream (browser-id requested-game-id stream &key known-lobby-version)
  (let* ((game (resolve-viewed-game browser-id requested-game-id))
         (me (find-lobby-member-by-browser browser-id))
         (lobby-sig (current-lobby-sig)))
    (if game
        (let ((viewer-id (viewer-player-id-in-game game browser-id))
              (reveal-all (game-over game))
              (snap (capture-game-snapshot game)))
          (encode-snapshot-object-for-viewer snap viewer-id reveal-all stream
                                             :game-obj game
                                             :browser-id browser-id
                                             :include-meta t
                                             :known-lobby-version known-lobby-version))
        (with-object (stream)
          (encode-object-member "status" "no-game" stream)
          (encode-object-member "phase" "LOBBY" stream)
          (encode-object-member "stateVersion" 0 stream)
          (encode-object-member "lobbyVersion" lobby-sig stream)
          (encode-object-member "yourPlayerId" (when me (lobby-member-id me)) stream)
          (encode-object-member "isSpectator" nil stream)
          (as-object-member ("lobby" stream)
            (encode-lobby-json browser-id stream))))))

(defun encode-full-response-for-viewer (browser-id &optional requested-game-id)
  (with-output-to-string (stream)
    (encode-viewer-state-to-stream browser-id requested-game-id stream)))

(defun save-history (state)
  (when state
    (let ((hist (game-history state)))
      (vector-push-extend (capture-game-snapshot state) hist)
      (when (> (length hist) 240)
        (let ((new-len (- (length hist) 40)))
          (replace hist hist :start1 0 :start2 40)
          (setf (fill-pointer hist) new-len))))
    (incf (game-move-count state))
    (bump-state-version state)
    (setf (game-last-step-time state) (get-internal-real-time))))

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
      (dolist (c (player-discard p))
        (reset-card-joker c)
        (push c all-discards))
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

(defun init-game (humans-or-name cpu-count &key (game-id "game_1") (game-speed 1.0d0) cpu-levels cpu-avg-level start-note)
  (let* ((state (make-instance 'game-state
                               :id game-id
                               :speed (or (parse-speed-seconds game-speed) 1.0d0)
                               :cpu-avg-level cpu-avg-level
                               :created-at (get-universal-time)))
         (human-players
           (cond
             ((stringp humans-or-name)
              (list (make-instance 'player
                                   :id "p1"
                                   :name (if (> (length (trim-string humans-or-name)) 0)
                                             (trim-string humans-or-name)
                                             "Player 1")
                                   :is-pc t
                                   :browser-id nil
                                   :last-seen (get-universal-time))))
             ((listp humans-or-name)
              (mapcar (lambda (m)
                        (if (typep m 'player)
                            (make-instance 'player
                                           :id (player-id m)
                                           :name (player-name m)
                                           :is-pc t
                                           :browser-id (player-browser-id m)
                                           :last-seen (player-last-seen m))
                            (make-instance 'player
                                           :id (lobby-member-id m)
                                           :name (lobby-member-name m)
                                           :is-pc t
                                           :browser-id (lobby-member-browser-id m)
                                           :last-seen (lobby-member-last-seen m))))
                      humans-or-name))
             (t nil)))
         (actual-cpu-count (max 0 (or cpu-count 2)))
         (actual-cpu-count (if (and (<= (length human-players) 1) (= actual-cpu-count 0))
                               1
                               actual-cpu-count))
         (resolved-levels
           (cond
             (cpu-levels
              (let ((clamped (loop for l in cpu-levels
                                   when (integerp l) collect (clamp-cpu-level l))))
                (if (and cpu-avg-level (< (length clamped) actual-cpu-count))
                    (append clamped (generate-cpu-levels-for-average
                                     (- actual-cpu-count (length clamped))
                                     cpu-avg-level))
                    clamped)))
             (cpu-avg-level
              (generate-cpu-levels-for-average actual-cpu-count cpu-avg-level))
             (t nil)))
         (cpu-players
           (loop for i from 0 below actual-cpu-count
                 for cpu-idx = (1+ i)
                 for explicit = (nth i resolved-levels)
                 for lvl = (if (integerp explicit)
                               (clamp-cpu-level explicit)
                               (1+ (random 10)))
                 for cpu-name = (format nil "CPU ~A (L~A)" cpu-idx lvl)
                 collect (make-instance 'player
                                        :id (format nil "cpu~A" cpu-idx)
                                        :name cpu-name
                                        :is-pc nil
                                        :k-level lvl)))
         (all-players (append human-players cpu-players)))
    (setf (game-phase state) "PLAYING")
    (when (> (length human-players) 1)
      (setf all-players (alexandria:shuffle (copy-list all-players))))
    (setf (game-players state) all-players)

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

    (let* ((human-indices (loop for p in (game-players state)
                                for idx from 0
                                when (player-is-pc p)
                                collect idx))
           (start-idx (if human-indices
                          (nth (random (length human-indices)) human-indices)
                          0))
           (first-p (nth start-idx (game-players state))))
      (setf (game-current-player-idx state) start-idx)
      (setf (game-message state)
            (format nil "~A~A's turn — draw a card!"
                    (or start-note "")
                    (if first-p (player-name first-p) "Player"))))

    (save-history state)
    state))

(defun create-and-register-game (humans cpu-count cpu-speed &key cpu-levels cpu-avg-level start-note)
  (let* ((gid (format nil "game_~A" *next-game-id*))
         (state (init-game humans cpu-count
                           :game-id gid
                           :game-speed cpu-speed
                           :cpu-levels cpu-levels
                           :cpu-avg-level cpu-avg-level
                           :start-note start-note)))
    (incf *next-game-id*)
    (setf (gethash gid *games*) state)
    (setf *game-state* state)
    (when (listp humans)
      (dolist (m humans)
        (when (typep m 'lobby-member)
          (remove-member-from-all-offers (lobby-member-id m))
          (setf (lobby-member-active-game-id m) gid))))
    (incf *lobby-version*)
    state))


(defun top-four-in-order-p (stack)
  (if (< (length stack) 4)
      nil
      (let ((non-jokers nil)
            (is-up t)
            (is-down t))
        (loop for c in stack
              for i from 0 below 4
              for eff-rank = (effective-card-rank c)
              for ord = (when eff-rank (get-rank-ordinal eff-rank))
              when ord
              do (push (cons i ord) non-jokers))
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
  (when rank-str
    (let ((ranks '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING")))
      (position rank-str ranks :test #'string=))))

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
      (let ((eff-top (effective-card-rank top-card top-joker-val)))
        (string= "true" (validate-sequence (card-rank top-card) (card-rank card) eff-top new-joker-val)))))

(defun distance-to-ace (ord)
  (min ord (- 13 ord)))

(defun stack-distance (stack joker-val)
  (let ((size (length stack)))
    (if (= size 0)
        13
        (let* ((top-card (first stack))
               (eff-rank (effective-card-rank top-card joker-val))
               (ord (when eff-rank (get-rank-ordinal eff-rank))))
          (if ord
              (distance-to-ace ord)
              13)))))


(defun cpu-ideal-next-ordinal (top-card top-joker-val)
  (if (null top-card)
      12
      (let* ((rank (effective-card-rank top-card top-joker-val))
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

(defun has-valid-seven-giveaway-card-p (p)
  (some (lambda (hc)
          (not (member (card-rank hc) '("ACE" "JOKER") :test #'string=)))
        (player-hand p)))

(defun opponent-has-eight-option-p (opp)
  (or (> (length (player-hand opp)) 0)
      (> (length (player-stack opp)) 1)
      (> (length (player-discard opp)) 0)))

(defun any-valid-eight-target-p (state p)
  (some (lambda (opp)
          (and (not (string= (player-id opp) (player-id p)))
               (opponent-has-eight-option-p opp)))
        (game-players state)))

(defun any-valid-ten-target-p (state p)
  (some (lambda (opp)
          (and (not (string= (player-id opp) (player-id p)))
               (top-four-in-order-p (player-stack opp))))
        (game-players state)))

(defun six-nine-skip-count (num-players)
  (max 1 (floor (1- num-players) 2)))

(defun queen-keep-count (num-players)
  (max 1 (floor num-players 2)))

(defun handle-discard (state p c)
  (let* ((hand (player-hand p))
         (rank (card-rank c))
         (num-players (length (game-players state))))
    (setf (player-hand p) (remove c hand :count 1 :test #'eq))
    (reset-card-joker c)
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
       (cond
         ((not (valid-seven-p state c))
          (setf (game-message state) (format nil "~A discarded 7 (did not match under-deck rule)." (player-name p)))
          (advance-turn state))
         ((not (has-valid-seven-giveaway-card-p p))
          (setf (game-message state) (format nil "~A discarded 7 (no eligible card in hand to give)." (player-name p)))
          (advance-turn state))
         (t
          (setf (game-effect-state state) `((:type . "SEVEN") (:player . ,(player-id p)))))))
       
      ((string= rank "EIGHT")
       (if (any-valid-eight-target-p state p)
           (setf (game-effect-state state) `((:type . "EIGHT") (:player . ,(player-id p))))
           (progn
             (setf (game-message state) (format nil "~A discarded 8 (no opponent cards available to steal)." (player-name p)))
             (advance-turn state))))
       
      ((string= rank "TEN")
       (if (any-valid-ten-target-p state p)
           (setf (game-effect-state state) `((:type . "TEN") (:player . ,(player-id p))))
           (progn
             (setf (game-message state) (format nil "~A discarded 10 (no opponent stack has 4 cards in order)." (player-name p)))
             (advance-turn state))))
       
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
           (progn
             (setf (game-message state) (format nil "~A discarded JOKER (no prior discards to recover)." (player-name p)))
             (advance-turn state))))
       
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
(defun resolve-eight-zone (opp preferred)
  (let ((order (cond
                 ((string= preferred "STACK") '("STACK" "HAND" "DISCARD"))
                 ((string= preferred "DISCARD") '("DISCARD" "STACK" "HAND"))
                 (t '("HAND" "STACK" "DISCARD")))))
    (dolist (z order)
      (when (cond
              ((string= z "HAND") (> (length (player-hand opp)) 0))
              ((string= z "STACK") (> (length (player-stack opp)) 1))
              ((string= z "DISCARD") (> (length (player-discard opp)) 0))
              (t nil))
        (return-from resolve-eight-zone z)))
    nil))

(defun get-best-eight-target-opp (state me preferred-opp)
  (if (and preferred-opp (opponent-has-eight-option-p preferred-opp))
      preferred-opp
      (let ((highest-threat -1)
            (best-opp nil))
        (dolist (p (game-players state))
          (when (and (not (string= (player-id p) (player-id me)))
                     (opponent-has-eight-option-p p))
            (let ((threat (opp-threat p (player-joker-val p))))
              (when (> threat highest-threat)
                (setf highest-threat threat)
                (setf best-opp p)))))
        best-opp)))

(defun get-discard-choice-8 (state me opp lvl)
  (declare (ignore state))
  (let ((preferred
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
            (t "HAND"))))
    (or (resolve-eight-zone opp preferred) "HAND")))

(defun get-discard-choice-10 (state me opp lvl)
  (declare (ignore state me lvl))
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
          (let* ((eff-top (effective-card-rank top (player-joker-val opp)))
                 (top-ord (when eff-top (get-rank-ordinal eff-top)))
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
       (let ((eight-opp (get-best-eight-target-opp state me opp)))
         (format nil "{\"player\":\"~A\", \"target-id\":\"~A\", \"choice\":\"~A\"}"
                 (player-id me)
                 (if eight-opp (player-id eight-opp) "")
                 (if eight-opp (get-discard-choice-8 state me eight-opp lvl) "HAND"))))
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
       ;; Pick a prior discard (index >= 1; index 0 is the Joker just discarded!)
       (let* ((d (player-discard me))
              (prior (rest d))
              (idx (when prior
                     (if (>= lvl 3)
                         (let ((q-pos (position "QUEEN" prior :key #'card-rank :test #'string=))
                               (e-pos (position "EIGHT" prior :key #'card-rank :test #'string=)))
                           (1+ (or q-pos e-pos 0)))
                         1))))
         (format nil "{\"player\":\"~A\", \"choice\":\"HAND\", \"card-idx-1\":~A}" (player-id me) (or idx 1))))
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
          for eff-rank = (effective-card-rank c)
          for ord = (when eff-rank (get-rank-ordinal eff-rank))
          when ord
          do (push (cons i ord) non-jokers))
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

(defun find-valid-play (hand stack joker-val &optional lock-stack-dir)
  ;; Returns (index . proposed-joker-val) of first valid play
  (let* ((top (first stack))
         (eff-top (when top (effective-card-rank top joker-val)))
         (top-ord (when eff-top (get-rank-ordinal eff-top)))
         (dir (when top-ord
                (if (and lock-stack-dir (>= (length stack) 2))
                    (or (get-stack-direction stack) (choose-best-direction hand top-ord))
                    (choose-best-direction hand top-ord)))))
    (loop for i from 0 below (length hand) do
          (let* ((c (nth i hand))
                 (r (card-rank c)))
            (if (string= r "JOKER")
                ;; try bridging
                (dolist (v '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING"))
                  (when (not (member v '("TWO" "ACE" "KING") :test #'string=))
                    (when (can-play-on top c joker-val v)
                      (let* ((v-ord (get-rank-ordinal v))
                             (is-valid-dir (or (null dir)
                                               (null top-ord)
                                               (if (eq dir :up)
                                                   (= (mod (- v-ord top-ord) 13) 1)
                                                   (= (mod (- top-ord v-ord) 13) 1)))))
                        (when is-valid-dir
                          (return-from find-valid-play (cons i v)))))))
                ;; normal card
                (when (can-play-on top c joker-val nil)
                  (let* ((c-ord (get-rank-ordinal r))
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
           (if (any-valid-eight-target-p state me)
               (incf val (cond
                           ((and (= lvl 5) opp (>= (length (player-hand opp)) 6)) 40) ; Anti-hoarder extreme value
                           ((= lvl 4) 30) ; Hoarder values steal to build hand
                           ((= lvl 2) 25) ; Sandbagger values steal
                           (t 20)))
               (setf val -1000000)))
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
        
        ;; Sequence card protection (allow discarding redundant duplicate copies)
        (when (and top-ord dir (not (string= r "JOKER")))
          (let* ((c-ord (get-rank-ordinal r))
                 (is-needed (if (eq dir :up)
                                (> c-ord top-ord)
                                (and (> c-ord 0) (< c-ord top-ord))))
                 (copy-count (count r hand :key #'card-rank :test #'string=)))
            (if (and is-needed (<= copy-count 1))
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
         (eff-top (when top (effective-card-rank top (player-joker-val me))))
         (top-ord (when eff-top (get-rank-ordinal eff-top)))
         (dir (when top-ord
                (choose-best-direction hand top-ord)))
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
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p))))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 0)))))

(defun cpu-level-1-turn (state p)
  ;; L1: Greedy. Always play to stack if possible. Else discard best card.
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p))))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p) (list "skip") (make-discard-action state p 1)))))

(defun cpu-level-2-turn (state p)
  ;; L2: Sandbagger. Holds cards if stack is low unless it has burst.
  (let ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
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
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p)))
         (opp (get-highest-threat-opp state p)))
    (declare (ignore opp))
    (if play
        (list "play" (car play) (cdr play))
        (if (player-has-played-to-stack p)
            (list "skip")
            (make-discard-action state p 9)))))

(defun cpu-level-10-turn (state p)
  ;; L10: Nash Approximator.
  ;; flawless execution, optimal risk management.
  (let* ((play (find-valid-play (player-hand p) (player-stack p) (player-joker-val p) (player-has-played-to-stack p))))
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

(defun valid-joker-rank-names ()
  '("THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN"))

(defun try-joker-stack-pair (top-card top-jval first-c second-c)
  "Check if FIRST-C plays validly on TOP-CARD and SECOND-C plays validly on FIRST-C.
Returns (values t first-joker-as second-joker-as) if valid, or NIL."
  (let ((first-is-joker (string= (card-rank first-c) "JOKER"))
        (second-is-joker (string= (card-rank second-c) "JOKER")))
    (when (and (null top-card) (or first-is-joker (string= (card-rank first-c) "ACE")))
      (return-from try-joker-stack-pair nil))
    (let ((first-cands (if first-is-joker (valid-joker-rank-names) (list nil)))
          (second-cands (if second-is-joker (valid-joker-rank-names) (list nil))))
      (dolist (fj first-cands)
        (when (can-play-on top-card first-c top-jval fj)
          (dolist (sj second-cands)
            (let ((first-eff (if first-is-joker fj (card-rank first-c))))
              (when (string= "true" (validate-sequence (card-rank first-c) (card-rank second-c) first-eff sj))
                (return-from try-joker-stack-pair (values t fj sj)))))))
      nil)))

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
                         (reset-card-joker c2)
                         (push c2 (player-stack target-p))
                         (sync-player-top-joker-val target-p)
                         (setf (game-message state) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c2))))))))
              ((string= etype "EIGHT")
               (let* ((target-id (cdr (assoc :target-id json)))
                      (target-p (find target-id (game-players state) :key #'player-id :test #'string=))
                      (raw-choice (cdr (assoc :choice json)))
                      (choice (when target-p (or (resolve-eight-zone target-p (or raw-choice "HAND")) raw-choice))))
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
                              (reset-card-joker c2)
                              (sync-player-top-joker-val target-p)
                              (push c2 (player-hand p))
                              (setf (game-message state) (format nil "~A stole from ~A's stack!" (player-name p) (player-name target-p)))))
                          (setf (game-message state) (format nil "~A couldn't take the last card from ~A's stack!" (player-name p) (player-name target-p)))))
                     ((string= choice "DISCARD")
                      (let ((c2 (pop (player-discard target-p))))
                        (when c2
                          (reset-card-joker c2)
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
                         (when c2
                           (reset-card-joker c2)
                           (push c2 (player-hand p)))))
                     (sync-player-top-joker-val target-p)
                     (setf (game-message state) (format nil "~A took 3 cards from ~A's stack!" (player-name p) (player-name target-p)))))))
              ((string= etype "QUEEN")
               (apply-queen-resolution state p effect json))
              ((string= etype "JOKER")
               (let* ((choice (cdr (assoc :choice json)))
                      (card-idx-1 (cdr (assoc :card-idx-1 json))))
                 (cond
                   ((string= choice "HAND")
                    (let* ((d (player-discard p))
                           (c2 (when (and (integerp card-idx-1) (>= card-idx-1 1) (< card-idx-1 (length d)))
                                 (nth card-idx-1 d))))
                      (when c2
                        (setf (player-discard p) (remove c2 d :count 1 :test #'eq))
                        (reset-card-joker c2)
                        (push c2 (player-hand p))
                        (setf (game-message state) (format nil "~A returned a discard to hand." (player-name p)))))))))))
        (error (e)
          (format *error-output* "~&CPU effect resolution error (~A): ~A~%" (player-name p) e)))
      (setf (game-effect-state state) nil)
      (when (eq p (nth (game-current-player-idx state) (game-players state)))
        (advance-turn state))
      (save-history state))))

(defun process-cpu-action (state p action-data)
  (let ((type (car action-data)))
    (cond
      ((string= type "skip")
       (setf (game-message state)
             (if (player-has-played-to-stack p)
                 (format nil "~A ended their turn." (player-name p))
                 (format nil "~A skipped their turn." (player-name p))))
       (advance-turn state)
       (save-history state))
      ((string= type "play")
       (let ((idx (cadr action-data))
             (jval (caddr action-data))
             (hand (player-hand p)))
         (let ((c (nth idx hand)))
           (setf (player-hand p) (append (subseq hand 0 idx) (subseq hand (1+ idx))))
           (if (string= (card-rank c) "JOKER")
               (setf (card-joker-as c) jval)
               (reset-card-joker c))
           (push c (player-stack p))
           (sync-player-top-joker-val p)
           (setf (player-has-played-to-stack p) t)
           (setf (game-message state)
                 (if (string= (card-rank c) "JOKER")
                     (format nil "~A played JOKER (as ~A)." (player-name p) jval)
                     (format nil "~A played ~A." (player-name p) (card-rank c))))
           (when (string= (card-rank c) "ACE")
             (setf (game-over state) t)
             (setf (game-message state) (format nil "~A Wins!" (player-name p))))
           (save-history state))))
      ((string= type "discard")
       (if (or (player-has-played-to-stack p) (player-has-discarded p))
           (when (eq p (nth (game-current-player-idx state) (game-players state)))
             (setf (game-message state)
                   (if (player-has-played-to-stack p)
                       (format nil "~A ended their turn." (player-name p))
                       (format nil "~A skipped their turn." (player-name p))))
             (advance-turn state)
             (save-history state))
           (let* ((idx (cadr action-data))
                  (hand (player-hand p))
                  (c (when (and (integerp idx) (>= idx 0) (< idx (length hand)))
                       (nth idx hand))))
             (if (null c)
                 (when (eq p (nth (game-current-player-idx state) (game-players state)))
                   (setf (game-message state)
                         (if (player-has-played-to-stack p)
                             (format nil "~A ended their turn." (player-name p))
                             (format nil "~A skipped their turn." (player-name p))))
                   (advance-turn state)
                   (save-history state))
                 (progn
                   (setf (player-has-discarded p) t)
                   (handle-discard state p c)
                   (save-history state)
                   ;; If the discard caused an effect (e.g. 7, 8, Q), resolve it immediately since AI can't click buttons
                   (resolve-cpu-effect state p)))))))))

(defun process-one-cpu-step (state)
  (when (and state (not (game-over state)))
    (let ((effect (game-effect-state state)))
      (when effect
        (let* ((owner-id (cdr (assoc :player effect)))
               (owner (find owner-id (game-players state) :key #'player-id :test #'string=)))
          (cond
            ((and owner (player-is-pc owner))
             (return-from process-one-cpu-step nil))
            (owner
             (resolve-cpu-effect state owner)
             (return-from process-one-cpu-step nil))
            (t
             (setf (game-effect-state state) nil))))))
    (let* ((idx (game-current-player-idx state))
           (p (nth idx (game-players state))))
      (when (and p (not (player-is-pc p)))
        (cond
          ((player-has-discarded p)
           (advance-turn state)
           (save-history state))
          ((not (player-has-drawn p))
           (let ((c (draw-card-from-deck state)))
             (when c
               (push c (player-hand p))))
           (setf (player-has-drawn p) t)
           (setf (game-message state) (format nil "~A drew a card." (player-name p)))
           (save-history state))
          (t
           (let* ((lvl (player-k-level p))
                  (action (if (null (player-hand p))
                              (list "skip")
                              (cond
                                ((= lvl 0) (cpu-level-0-turn state p))
                                ((= lvl 1) (cpu-level-1-turn state p))
                                ((= lvl 2) (cpu-level-2-turn state p))
                                ((= lvl 3) (cpu-level-3-turn state p))
                                ((= lvl 4) (cpu-level-4-turn state p))
                                ((= lvl 5) (cpu-level-5-turn state p))
                                ((= lvl 6) (cpu-level-6-turn state p))
                                ((= lvl 7) (cpu-level-7-turn state p))
                                ((= lvl 8) (cpu-level-8-turn state p))
                                ((= lvl 9) (cpu-level-9-turn state p))
                                (t         (cpu-level-10-turn state p))))))
             (process-cpu-action state p action))))))))

;;; --- Universal Server-Side CPU Timer (Per-Game Offer Speed) ---
(defun cpu-step-due-p (state)
  (when (and state (not (game-over state)))
    (let ((effect (game-effect-state state)))
      (if effect
          (let* ((owner-id (cdr (assoc :player effect)))
                 (owner (find owner-id (game-players state) :key #'player-id :test #'string=)))
            (and owner (not (player-is-pc owner))))
          (let ((p (nth (game-current-player-idx state) (game-players state))))
            (and p (not (player-is-pc p))))))))

(defun prune-finished-games ()
  (let ((now (get-universal-time))
        (to-remove nil))
    (maphash (lambda (gid game)
               (when (and (game-over game)
                          (> (- now (game-created-at game)) +finished-game-ttl-seconds+)
                          (not (some (lambda (m)
                                       (let ((ag (lobby-member-active-game-id m)))
                                         (and (non-empty-string-p ag) (string= ag gid))))
                                     *lobby-players*)))
                 (push gid to-remove)))
             *games*)
    (dolist (gid to-remove)
      (remhash gid *games*))))

(defun ensure-cpu-timer-thread ()
  (let ((gen (incf *cpu-timer-generation*)))
    (setf *cpu-timer-thread*
          (bt:make-thread
           (lambda ()
             (let ((tick 0)
                   (has-games nil))
               (loop while (= gen *cpu-timer-generation*) do
                 (sleep (if has-games 0.08 0.25))
                 (incf tick)
                 (handler-case
                     (bt:with-lock-held (*game-lock*)
                       (when (= gen *cpu-timer-generation*)
                         (setf has-games (plusp (hash-table-count *games*)))
                         (when has-games
                           (let ((now-internal (get-internal-real-time))
                                 (units (float internal-time-units-per-second 1.0d0)))
                             (maphash (lambda (gid state)
                                        (declare (ignore gid))
                                        (when (cpu-step-due-p state)
                                          (let ((elapsed-sec (/ (- now-internal (game-last-step-time state))
                                                                units)))
                                            (when (>= elapsed-sec (game-speed state))
                                              (setf (game-last-step-time state) now-internal)
                                              (process-one-cpu-step state)))))
                                      *games*)))
                         (when (= (mod tick 100) 0)
                           (prune-finished-games))))
                   (error (e)
                     (format *error-output* "~&Universal CPU timer error: ~A~%" e)
                     (force-output *error-output*))))))
           :name "aces-universal-cpu-timer"))))

;;; --- Turn & Ownership Authorization ---
(defun resolve-authorized-turn-player (state player-param browser-id &key require-current-turn require-no-effect)
  (when (or (null state) (game-over state))
    (return-from resolve-authorized-turn-player
      (values nil "no-active-game" "No active game.")))
  (let* ((bid (trim-string browser-id))
         (pid-param (trim-string player-param))
         (p-by-browser (when (> (length bid) 0)
                         (find bid (game-players state)
                               :key #'player-browser-id
                               :test (lambda (a b) (and a b (string= a b))))))
         (p-by-id (when (> (length pid-param) 0)
                    (find pid-param (game-players state) :key #'player-id :test #'string=)))
         (p nil))
    (cond
      (p-by-browser
       (when (and (> (length pid-param) 0)
                  (not (string= pid-param (player-id p-by-browser))))
         (return-from resolve-authorized-turn-player
           (values nil "unauthorized" "Action does not match your player seat.")))
       (setf p p-by-browser))
      (p-by-id
       (if (null (player-browser-id p-by-id))
           (setf p p-by-id)
           (return-from resolve-authorized-turn-player
             (values nil "unauthorized" "You do not control that player seat."))))
      (t
       (return-from resolve-authorized-turn-player
         (values nil "unauthorized" "Player not found or not seated in this game."))))
    (when (not (player-is-pc p))
      (return-from resolve-authorized-turn-player
        (values nil "unauthorized" "Cannot act for a CPU player.")))
    (when (and require-no-effect (game-effect-state state))
      (return-from resolve-authorized-turn-player
        (values nil "effect-pending" "Wait for the active card ability to resolve.")))
    (when (and require-current-turn
               (not (eq p (nth (game-current-player-idx state) (game-players state)))))
      (return-from resolve-authorized-turn-player
        (values nil "not-your-turn" "It is not your turn.")))
    (values p nil nil)))

(defun json-error-response (reason message &key browser-id requested-game-id include-state)
  (with-output-to-string (stream)
    (with-object (stream)
      (encode-object-member "status" "error" stream)
      (encode-object-member "reason" reason stream)
      (encode-object-member "error" message stream)
      (encode-object-member "message" message stream)
      (when include-state
        (as-object-member ("state" stream)
          (encode-viewer-state-to-stream browser-id requested-game-id stream))))))

(defun json-ok-with-state (browser-id &key requested-game-id extra-alist)
  (with-output-to-string (stream)
    (with-object (stream)
      (encode-object-member "status" "ok" stream)
      (dolist (pair extra-alist)
        (encode-object-member (car pair) (cdr pair) stream))
      (as-object-member ("state" stream)
        (encode-viewer-state-to-stream browser-id requested-game-id stream)))))

;;; --- HTTP API Handlers ---
(defun req-param (name)
  (when (and (boundp '*request*) *request*)
    (or (cdr (assoc name (get-parameters* *request*) :test #'string-equal))
        (cdr (assoc name (post-parameters* *request*) :test #'string-equal)))))

(define-easy-handler (api-health :uri "/api/health") ()
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  "{\"ok\":true}")

(define-easy-handler (api-sync-client :uri "/api/sync-client") (browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (with-output-to-string (stream)
          (with-object (stream)
            (encode-object-member "status" "ok" stream)
            (encode-object-member "gameSpeed" (if game (game-speed game) 1.0d0) stream)))))))

(define-easy-handler (api-speed :uri "/api/speed") (speed browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((speed (or speed (req-param "speed")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (cond
          ((null game)
           (json-error-response "no-active-game" "No active game."))
          ((> (count-if #'player-is-pc (game-players game)) 1)
           (json-error-response "speed-locked" "CPU speed was decided in the game offer."))
          (t
           (multiple-value-bind (p reason msg)
               (resolve-authorized-turn-player game nil browserId)
             (if (null p)
                 (json-error-response reason msg)
                 (let ((parsed-speed (parse-speed-seconds speed)))
                   (when parsed-speed
                     (setf (game-speed game) parsed-speed)
                     (bump-state-version game))
                   (json-ok-with-state browserId
                                       :requested-game-id gameId
                                       :extra-alist (list (cons "gameSpeed" (game-speed game)))))))))))))

(define-easy-handler (api-cpu-turn :uri "/api/cpu-turn") ()
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (encode-json-to-string '((:status . "ok"))))

(define-easy-handler (api-state :uri "/api/state") (browserId gameId km kl kg)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId")))
        (km (or km (req-param "km")))
        (kl (or kl (req-param "kl")))
        (kg (or kg (req-param "kg"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let* ((game (resolve-viewed-game browserId gameId))
             (me (find-lobby-member-by-browser browserId))
             (my-active-gid (when me (lobby-member-active-game-id me)))
             (lobby-sig (current-lobby-sig)))
        (cond
          (game
           (let* ((cur-gid (game-id game))
                  (cur-ver (write-to-string (game-state-version game)))
                  (spectate-switch-pending (and (non-empty-string-p gameId)
                                                (non-empty-string-p my-active-gid)
                                                (gethash my-active-gid *games*)
                                                (not (string= my-active-gid cur-gid)))))
             (if (and (not spectate-switch-pending)
                      (non-empty-string-p kg)
                      (string= kg cur-gid)
                      (non-empty-string-p km)
                      (string= km cur-ver))
                 "{\"unchanged\":true}"
                 (with-output-to-string (stream)
                   (encode-viewer-state-to-stream browserId gameId stream :known-lobby-version kl)))))
          (t
           (if (and (non-empty-string-p kg)
                    (string= kg "lobby")
                    (non-empty-string-p kl)
                    (string= kl lobby-sig))
               "{\"unchanged\":true}"
               (with-output-to-string (stream)
                 (encode-viewer-state-to-stream browserId gameId stream :known-lobby-version kl)))))))))

(define-easy-handler (api-lobby-join :uri "/api/lobby/join") (name browserId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((name (or name (req-param "name")))
        (browserId (or browserId (req-param "browserId"))))
    (bt:with-lock-held (*game-lock*)
      (multiple-value-bind (member err)
          (upsert-lobby-member name browserId)
        (if err
            (json-error-response "lobby-join-failed" err)
            (json-ok-with-state browserId
                                :extra-alist (list (cons "yourPlayerId" (lobby-member-id member)))))))))

(define-easy-handler (api-lobby-leave :uri "/api/lobby/leave") (browserId targetId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (targetId (or targetId (req-param "targetId"))))
    (bt:with-lock-held (*game-lock*)
      (let ((target (if (non-empty-string-p targetId)
                        (find-lobby-member-by-id targetId)
                        (find-lobby-member-by-browser browserId))))
        (when (and target (member-busy-game target))
          (return-from api-lobby-leave
            (json-error-response "player-busy" "Cannot unregister while in an active game.")))
        (when target
          (remove-member-from-all-offers (lobby-member-id target))
          (setf *lobby-players* (remove target *lobby-players* :test #'eq))
          (incf *lobby-version*)))
      (json-ok-with-state browserId))))

(define-easy-handler (api-lobby-reset :uri "/api/lobby/reset") (browserId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId"))))
    (bt:with-lock-held (*game-lock*)
      (clrhash *games*)
      (setf *next-game-id* 1)
      (setf *game-offers* nil)
      (setf *next-offer-id* 1)
      (setf *lobby-players* nil)
      (setf *next-human-id* 1)
      (setf *game-state* nil)
      (incf *lobby-version*)
      (json-ok-with-state browserId))))

(define-easy-handler (api-offers-create :uri "/api/offers/create") (browserId humanSeats cpuCount cpuSpeed targets cpuLevels cpuAvgLevel)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (humanSeats (or humanSeats (req-param "humanSeats")))
        (cpuCount (or cpuCount (req-param "cpuCount")))
        (cpuSpeed (or cpuSpeed (req-param "cpuSpeed")))
        (targets (or targets (req-param "targets")))
        (cpuLevels (or cpuLevels (req-param "cpuLevels")))
        (cpuAvgLevel (or cpuAvgLevel (req-param "cpuAvgLevel"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((caller (find-lobby-member-by-browser browserId)))
        (cond
          ((null caller)
           (json-error-response "not-registered" "Register your player name first."))
          ((member-busy-game caller)
           (json-error-response "player-busy" "You are already in an active game."))
          (t
           (let* ((seats (parse-int-clamped humanSeats 1 +max-human-seats+ 2))
                  (raw-cpus (parse-int-clamped cpuCount +min-cpu-count+ +max-cpu-count+ 2))
                  (cpus (if (and (= seats 1) (= raw-cpus 0)) 1 raw-cpus))
                  (spd (or (parse-speed-seconds cpuSpeed) 1.0d0))
                  (levels (when (> cpus 0) (parse-cpu-levels-param cpuLevels cpus)))
                  (avg-level (when (and (> cpus 0) (null levels)) (parse-avg-level cpuAvgLevel)))
                  (raw-targets (split-comma-list targets))
                  (target-ids
                    (when (and raw-targets
                               (not (some (lambda (tstr) (string-equal tstr "Any")) raw-targets)))
                      (let ((valid (loop for tid in raw-targets
                                         for m = (find-lobby-member-by-id tid)
                                         when (and m (not (eq m caller)))
                                         collect (lobby-member-id m))))
                        (when valid
                          (adjoin (lobby-member-id caller) valid :test #'string=))))))
             (remove-member-from-all-offers (lobby-member-id caller))
             (if (= seats 1)
                 (let ((state (create-and-register-game
                               (list caller)
                               cpus
                               spd
                               :cpu-levels levels
                               :cpu-avg-level avg-level
                               :start-note (format nil "Solo game (~A CPU~P, ~,1Fs speed~A). "
                                                   cpus cpus spd
                                                   (format-cpu-level-note cpus levels avg-level)))))
                   (json-ok-with-state browserId
                                       :extra-alist (list (cons "gameStarted" t)
                                                          (cons "gameId" (game-id state)))))
                 (let ((offer (make-instance 'game-offer
                                             :id *next-offer-id*
                                             :creator-id (lobby-member-id caller)
                                             :human-seats seats
                                             :joined-ids (list (lobby-member-id caller))
                                             :cpu-count cpus
                                             :cpu-speed spd
                                             :cpu-levels levels
                                             :cpu-avg-level avg-level
                                             :target-ids target-ids)))
                   (incf *next-offer-id*)
                   (push offer *game-offers*)
                   (setf *game-offers* (sort *game-offers* #'< :key #'offer-id))
                   (incf *lobby-version*)
                   (json-ok-with-state browserId
                                       :extra-alist (list (cons "gameStarted" nil)
                                                          (cons "offerId" (offer-id offer)))))))))))))

(define-easy-handler (api-offers-accept :uri "/api/offers/accept") (browserId offerId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (offerId (or offerId (req-param "offerId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((caller (find-lobby-member-by-browser browserId))
            (offer (find-offer-by-id offerId)))
        (cond
          ((null caller)
           (json-error-response "not-registered" "Register your player name first."))
          ((member-busy-game caller)
           (json-error-response "player-busy" "You are already in an active game."))
          ((null offer)
           (json-error-response "offer-not-found" "That offer is no longer available."))
          ((member (lobby-member-id caller) (offer-joined-ids offer) :test #'string=)
           (json-error-response "already-joined" "You already joined this offer."))
          ((and (offer-target-ids offer)
                (not (member (lobby-member-id caller) (offer-target-ids offer) :test #'string=)))
           (json-error-response "not-targeted" "You are not invited to this private offer."))
          (t
           ;; Remove caller from any OTHER offers they created or joined
           (let ((cid (lobby-member-id caller)))
             (setf *game-offers*
                   (remove-if (lambda (o)
                                (and (not (eq o offer))
                                     (string= (offer-creator-id o) cid)))
                              *game-offers*))
             (dolist (o *game-offers*)
               (when (and (not (eq o offer))
                          (member cid (offer-joined-ids o) :test #'string=))
                 (setf (offer-joined-ids o) (remove cid (offer-joined-ids o) :test #'string=))))
             (setf (offer-joined-ids offer) (append (offer-joined-ids offer) (list cid))))
           (let ((joined-members (valid-offer-joined-members offer)))
             (if (>= (length joined-members) (offer-human-seats offer))
                 (let* ((cpus (offer-cpu-count offer))
                        (spd (offer-cpu-speed offer))
                        (lvls (offer-cpu-levels offer))
                        (avg-lvl (offer-cpu-avg-level offer)))
                   (setf *game-offers* (remove offer *game-offers* :test #'eq))
                   (let ((state (create-and-register-game
                                 joined-members
                                 cpus
                                 spd
                                 :cpu-levels lvls
                                 :cpu-avg-level avg-lvl
                                 :start-note (format nil "Offer accepted (~A CPU~P, ~,1Fs speed~A). "
                                                     cpus cpus spd
                                                     (format-cpu-level-note cpus lvls avg-lvl)))))
                     (json-ok-with-state browserId
                                         :extra-alist (list (cons "gameStarted" t)
                                                            (cons "gameId" (game-id state))))))
                 (progn
                   (incf *lobby-version*)
                   (json-ok-with-state browserId
                                       :extra-alist (list (cons "gameStarted" nil)
                                                          (cons "offerId" (offer-id offer)))))))))))))

(define-easy-handler (api-offers-start :uri "/api/offers/start") (browserId offerId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (offerId (or offerId (req-param "offerId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((caller (find-lobby-member-by-browser browserId))
            (offer (find-offer-by-id offerId)))
        (cond
          ((null caller)
           (json-error-response "not-registered" "Register your player name first."))
          ((null offer)
           (json-error-response "offer-not-found" "That offer is no longer available."))
          ((not (string= (lobby-member-id caller) (offer-creator-id offer)))
           (json-error-response "unauthorized" "Only the offer creator can start early."))
          (t
           (let ((joined-members (valid-offer-joined-members offer)))
             (if (< (length joined-members) 2)
                 (json-error-response "not-enough-players" "Need at least 2 human players to start this offer.")
                 (let ((cpus (offer-cpu-count offer))
                       (spd (offer-cpu-speed offer))
                       (lvls (offer-cpu-levels offer))
                       (avg-lvl (offer-cpu-avg-level offer)))
                   (setf *game-offers* (remove offer *game-offers* :test #'eq))
                   (let ((state (create-and-register-game
                                 joined-members
                                 cpus
                                 spd
                                 :cpu-levels lvls
                                 :cpu-avg-level avg-lvl
                                 :start-note (format nil "Started early (~A CPU~P, ~,1Fs speed~A). "
                                                     cpus cpus spd
                                                     (format-cpu-level-note cpus lvls avg-lvl)))))
                     (json-ok-with-state browserId
                                         :extra-alist (list (cons "gameStarted" t)
                                                            (cons "gameId" (game-id state))))))))))))))

(define-easy-handler (api-offers-cancel :uri "/api/offers/cancel") (browserId offerId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (offerId (or offerId (req-param "offerId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((caller (find-lobby-member-by-browser browserId))
            (offer (find-offer-by-id offerId)))
        (when (and caller offer (string= (lobby-member-id caller) (offer-creator-id offer)))
          (setf *game-offers* (remove offer *game-offers* :test #'eq))
          (incf *lobby-version*))
        (json-ok-with-state browserId)))))

(define-easy-handler (api-offers-leave :uri "/api/offers/leave") (browserId offerId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (offerId (or offerId (req-param "offerId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((caller (find-lobby-member-by-browser browserId))
            (offer (find-offer-by-id offerId)))
        (when (and caller offer)
          (let ((cid (lobby-member-id caller)))
            (if (string= cid (offer-creator-id offer))
                (setf *game-offers* (remove offer *game-offers* :test #'eq))
                (setf (offer-joined-ids offer) (remove cid (offer-joined-ids offer) :test #'string=)))
            (incf *lobby-version*)))
        (json-ok-with-state browserId)))))

(define-easy-handler (api-server-info :uri "/api/server-info") ()
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (with-output-to-string (stream)
    (with-object (stream)
      (encode-object-member "port" (parse-port-env 8080) stream))))

(define-easy-handler (api-draw :uri "/api/draw") (player browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((player (or player (req-param "player")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (multiple-value-bind (p reason msg)
            (resolve-authorized-turn-player game player browserId
                                            :require-current-turn t
                                            :require-no-effect t)
          (cond
            ((null p)
             (json-error-response reason msg :browser-id browserId :requested-game-id gameId :include-state t))
            ((player-has-drawn p)
             (json-error-response "already-drawn" "You already drew a card this turn."
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            (t
             (let ((c (draw-card-from-deck game)))
               (when c
                 (push c (player-hand p))
                 (setf (player-has-drawn p) t)
                 (setf (game-message game) (format nil "~A drew a card." (player-name p)))
                 (save-history game)))
             (json-ok-with-state browserId :requested-game-id gameId))))))))

(define-easy-handler (api-play :uri "/api/play") (player cardIdx jokerval cardRank cardSuit browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((player (or player (req-param "player")))
        (cardIdx (or cardIdx (req-param "cardIdx")))
        (jokerval (or jokerval (req-param "jokerval")))
        (cardRank (or cardRank (req-param "cardRank")))
        (cardSuit (or cardSuit (req-param "cardSuit")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (multiple-value-bind (p reason msg)
            (resolve-authorized-turn-player game player browserId
                                            :require-current-turn t
                                            :require-no-effect t)
          (cond
            ((null p)
             (json-error-response reason msg :browser-id browserId :requested-game-id gameId :include-state t))
            ((not (player-has-drawn p))
             (setf (game-message game) "Draw a card first!")
             (bump-state-version game)
             (json-error-response "must-draw" "Draw a card first!"
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            ((player-has-discarded p)
             (setf (game-message game) "Cannot play to stack after discarding!")
             (bump-state-version game)
             (json-error-response "already-discarded" "Cannot play to stack after discarding!"
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            (t
             (let* ((idx (when (non-empty-string-p cardIdx)
                           (ignore-errors (parse-integer (trim-string cardIdx) :junk-allowed nil))))
                    (hand (player-hand p)))
               (if (or (null idx) (< idx 0) (>= idx (length hand)))
                   (json-error-response "invalid-card" "Invalid card selection."
                                        :browser-id browserId :requested-game-id gameId :include-state t)
                   (let* ((c (nth idx hand))
                          (is-joker (string= (card-rank c) "JOKER"))
                          (top-card (first (player-stack p))))
                     (when (and (non-empty-string-p cardRank)
                                (or (not (string-equal (card-rank c) (trim-string cardRank)))
                                    (and (non-empty-string-p cardSuit)
                                         (not (string-equal (card-suit c) (trim-string cardSuit))))))
                       (return-from api-play
                         (json-error-response "stale-hand" "Your hand just updated — tap the card again."
                                              :browser-id browserId :requested-game-id gameId :include-state t)))
                     (if (and is-joker (not top-card))
                         (progn
                           (setf (game-message game) "Cannot start a stack with a Joker!")
                           (bump-state-version game)
                           (json-error-response "invalid-play" "Cannot start a stack with a Joker!"
                                                :browser-id browserId :requested-game-id gameId :include-state t))
                         (let ((proposed-joker-val
                                 (if (and is-joker jokerval (not (string= jokerval "")))
                                     (string-upcase jokerval)
                                     (when is-joker
                                       (let ((ideal (cpu-ideal-next-ordinal top-card (player-joker-val p))))
                                         (when ideal
                                           (nth ideal '("ACE" "TWO" "THREE" "FOUR" "FIVE" "SIX" "SEVEN" "EIGHT" "NINE" "TEN" "JACK" "QUEEN" "KING"))))))))
                           (cond
                             ((and is-joker (or (null proposed-joker-val)
                                                (member proposed-joker-val '("ACE" "TWO" "KING") :test #'string=)))
                              (setf (game-message game) "Cannot use Joker as 2, Ace, or King!")
                              (bump-state-version game)
                              (json-error-response "invalid-play" "Cannot use Joker as 2, Ace, or King!"
                                                   :browser-id browserId :requested-game-id gameId :include-state t))
                             ((not (can-play-on top-card c (player-joker-val p) proposed-joker-val))
                              (setf (game-message game) "Invalid play!")
                              (bump-state-version game)
                              (json-error-response "invalid-play" "Invalid play!"
                                                   :browser-id browserId :requested-game-id gameId :include-state t))
                             (t
                              (setf (player-hand p) (append (subseq hand 0 idx) (subseq hand (1+ idx))))
                              (if is-joker
                                  (setf (card-joker-as c) proposed-joker-val)
                                  (reset-card-joker c))
                              (push c (player-stack p))
                              (sync-player-top-joker-val p)
                              (setf (player-has-played-to-stack p) t)
                              (setf (game-message game)
                                    (if is-joker
                                        (format nil "~A played JOKER (as ~A) to stack." (player-name p) proposed-joker-val)
                                        (format nil "~A played ~A to stack." (player-name p) (card-rank c))))
                              (when (string= (card-rank c) "ACE")
                                (setf (game-over game) t)
                                (setf (game-message game) (format nil "~A Wins!" (player-name p))))
                              (save-history game)
                              (json-ok-with-state browserId :requested-game-id gameId)))))))))))))))

(define-easy-handler (api-skip :uri "/api/skip") (player browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((player (or player (req-param "player")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (multiple-value-bind (p reason msg)
            (resolve-authorized-turn-player game player browserId
                                            :require-current-turn t
                                            :require-no-effect t)
          (cond
            ((null p)
             (json-error-response reason msg :browser-id browserId :requested-game-id gameId :include-state t))
            ((not (player-has-drawn p))
             (setf (game-message game) "Draw a card first!")
             (bump-state-version game)
             (json-error-response "must-draw" "Draw a card first!"
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            (t
             (setf (game-message game)
                   (if (player-has-played-to-stack p)
                       (format nil "~A ended their turn." (player-name p))
                       (format nil "~A skipped their turn." (player-name p))))
             (advance-turn game)
             (save-history game)
             (json-ok-with-state browserId :requested-game-id gameId))))))))

(define-easy-handler (api-discard :uri "/api/discard") (player cardIdx cardRank cardSuit browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((player (or player (req-param "player")))
        (cardIdx (or cardIdx (req-param "cardIdx")))
        (cardRank (or cardRank (req-param "cardRank")))
        (cardSuit (or cardSuit (req-param "cardSuit")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (multiple-value-bind (p reason msg)
            (resolve-authorized-turn-player game player browserId
                                            :require-current-turn t
                                            :require-no-effect t)
          (cond
            ((null p)
             (json-error-response reason msg :browser-id browserId :requested-game-id gameId :include-state t))
            ((not (player-has-drawn p))
             (setf (game-message game) "Draw a card first!")
             (bump-state-version game)
             (json-error-response "must-draw" "Draw a card first!"
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            ((player-has-played-to-stack p)
             (setf (game-message game) "Cannot discard after playing to stack!")
             (bump-state-version game)
             (json-error-response "already-played" "Cannot discard after playing to stack!"
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            ((player-has-discarded p)
             (json-error-response "already-discarded" "Already discarded this turn."
                                  :browser-id browserId :requested-game-id gameId :include-state t))
            (t
             (let* ((idx (when (non-empty-string-p cardIdx)
                           (ignore-errors (parse-integer (trim-string cardIdx) :junk-allowed nil))))
                    (hand (player-hand p)))
               (if (or (null idx) (< idx 0) (>= idx (length hand)))
                   (json-error-response "invalid-card" "Invalid card selection."
                                        :browser-id browserId :requested-game-id gameId :include-state t)
                   (let ((c (nth idx hand)))
                     (when (and (non-empty-string-p cardRank)
                                (or (not (string-equal (card-rank c) (trim-string cardRank)))
                                    (and (non-empty-string-p cardSuit)
                                         (not (string-equal (card-suit c) (trim-string cardSuit))))))
                       (return-from api-discard
                         (json-error-response "stale-hand" "Your hand just updated — tap the card again."
                                              :browser-id browserId :requested-game-id gameId :include-state t)))
                     (setf (player-has-discarded p) t)
                     (handle-discard game p c)
                     (save-history game)
                     (json-ok-with-state browserId :requested-game-id gameId)))))))))))

(define-easy-handler (api-resolve-effect :uri "/api/resolve-effect") (browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let* ((body (raw-post-data :force-text t))
             (json (when (non-empty-string-p body) (decode-json-from-string body)))
             (req-game-id (if (non-empty-string-p gameId) gameId (cdr (assoc :game-id json))))
             (req-browser-id (if (non-empty-string-p browserId) browserId (cdr (assoc :browser-id json))))
             (game (resolve-viewed-game req-browser-id req-game-id)))
        (if (or (null game) (game-over game) (null (game-effect-state game)))
            (json-error-response "no-effect" "No active card ability to resolve."
                                 :browser-id req-browser-id :requested-game-id req-game-id :include-state t)
            (let* ((player-id (cdr (assoc :player json)))
                   (effect (game-effect-state game))
                   (effect-owner-id (cdr (assoc :player effect)))
                   (type (cdr (assoc :type effect)))
                   (choice (cdr (assoc :choice json))))
              (multiple-value-bind (p reason msg)
                  (resolve-authorized-turn-player game (or player-id effect-owner-id) req-browser-id)
                (cond
                  ((null p)
                   (json-error-response reason msg :browser-id req-browser-id :requested-game-id req-game-id :include-state t))
                  ((not (string= (player-id p) effect-owner-id))
                   (json-error-response "unauthorized" "Wait for the active player to resolve their ability."
                                        :browser-id req-browser-id :requested-game-id req-game-id :include-state t))
                  ((and (stringp choice) (string-equal choice "SKIP")
                        (member type '("SEVEN" "EIGHT" "TEN" "JOKER") :test #'string=))
                   (setf (game-message game) (format nil "~A skipped the ~A ability." (player-name p) type))
                   (setf (game-effect-state game) nil)
                   (advance-turn game)
                   (save-history game)
                   (json-ok-with-state req-browser-id :requested-game-id req-game-id))
                  (t
                   (cond
                     ((string= type "SEVEN")
                      (let* ((target-id (cdr (assoc :target-id json)))
                             (card-idx (cdr (assoc :card-idx json)))
                             (target-p (find target-id (game-players game) :key #'player-id :test #'string=))
                             (c (when (and (integerp card-idx) (>= card-idx 0) (< card-idx (length (player-hand p))))
                                  (nth card-idx (player-hand p)))))
                        (cond
                          ((or (null target-p) (string= (player-id target-p) (player-id p)))
                           (return-from api-resolve-effect
                             (json-error-response "invalid-target" "Choose an opponent to place the card on."
                                                  :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))
                          ((null c)
                           (return-from api-resolve-effect
                             (json-error-response "invalid-card" "Select a card from your hand first."
                                                  :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))
                          ((or (string= (card-rank c) "ACE") (string= (card-rank c) "JOKER"))
                           (setf (game-message game) "Cannot give an Ace or Joker with a 7!")
                           (bump-state-version game)
                           (return-from api-resolve-effect
                             (json-error-response "invalid-play" "Cannot give an Ace or Joker with a 7!"
                                                  :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))
                          (t
                           (setf (player-hand p) (remove c (player-hand p) :count 1 :test #'eq))
                           (reset-card-joker c)
                           (push c (player-stack target-p))
                           (sync-player-top-joker-val target-p)
                           (setf (game-message game) (format nil "~A ruined ~A's stack with ~A!" (player-name p) (player-name target-p) (card-rank c)))))))
                     ((string= type "EIGHT")
                      (let* ((target-id (cdr (assoc :target-id json)))
                             (target-p (find target-id (game-players game) :key #'player-id :test #'string=)))
                        (when (or (null target-p) (string= (player-id target-p) (player-id p)))
                          (return-from api-resolve-effect
                            (json-error-response "invalid-target" "Choose an opponent to steal from."
                                                 :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))
                        (cond
                          ((and (stringp choice) (string= choice "HAND"))
                           (let ((h (player-hand target-p)))
                             (if h
                                 (let ((c (nth (random (length h)) h)))
                                   (setf (player-hand target-p) (remove c h :count 1 :test #'eq))
                                   (push c (player-hand p))
                                   (setf (game-message game) (format nil "~A stole a card from ~A!" (player-name p) (player-name target-p))))
                                 (when (any-valid-eight-target-p game p)
                                   (return-from api-resolve-effect
                                     (json-error-response "invalid-choice" "That opponent's hand is empty — pick another option."
                                                          :browser-id req-browser-id :requested-game-id req-game-id :include-state t))))))
                          ((and (stringp choice) (string= choice "STACK"))
                           (if (> (length (player-stack target-p)) 1)
                               (let ((c (pop (player-stack target-p))))
                                 (when c
                                   (reset-card-joker c)
                                   (sync-player-top-joker-val target-p)
                                   (push c (player-hand p))
                                   (setf (game-message game) (format nil "~A stole from ~A's stack!" (player-name p) (player-name target-p)))))
                               (when (any-valid-eight-target-p game p)
                                 (return-from api-resolve-effect
                                   (json-error-response "invalid-choice" "Nothing to steal from that stack — pick another option."
                                                        :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))))
                          ((and (stringp choice) (string= choice "DISCARD"))
                           (let ((d (player-discard target-p)))
                             (if d
                                 (let ((c (pop (player-discard target-p))))
                                   (when c
                                     (reset-card-joker c)
                                     (push c (player-hand p))
                                     (setf (game-message game) (format nil "~A stole from ~A's discard!" (player-name p) (player-name target-p)))))
                                 (when (any-valid-eight-target-p game p)
                                   (return-from api-resolve-effect
                                     (json-error-response "invalid-choice" "Nothing to steal from that discard — pick another option."
                                                          :browser-id req-browser-id :requested-game-id req-game-id :include-state t))))))
                          (t
                           (return-from api-resolve-effect
                             (json-error-response "invalid-choice" "Choose Hand, Stack, or Discard."
                                                  :browser-id req-browser-id :requested-game-id req-game-id :include-state t))))))
                     ((string= type "TEN")
                      (let* ((target-id (cdr (assoc :target-id json)))
                             (target-p (find target-id (game-players game) :key #'player-id :test #'string=)))
                        (if (and target-p
                                 (not (string= (player-id target-p) (player-id p)))
                                 (stringp choice)
                                 (string= choice "STACK")
                                 (top-four-in-order-p (player-stack target-p)))
                            (progn
                              (dotimes (i 3)
                                (let ((c (pop (player-stack target-p))))
                                  (when c
                                    (reset-card-joker c)
                                    (push c (player-hand p)))))
                              (sync-player-top-joker-val target-p)
                              (setf (game-message game) (format nil "~A took 3 cards from ~A's stack!" (player-name p) (player-name target-p))))
                            (when (any-valid-ten-target-p game p)
                              (return-from api-resolve-effect
                                (json-error-response "invalid-target" "Target does not have 4 sequential stack cards."
                                                     :browser-id req-browser-id :requested-game-id req-game-id :include-state t))))))
                     ((string= type "QUEEN")
                      (apply-queen-resolution game p effect json))
                     ((string= type "JOKER")
                      (let* ((card-idx-1 (cdr (assoc :card-idx-1 json)))
                             (card-idx-2 (cdr (assoc :card-idx-2 json)))
                             (d (player-discard p)))
                        (cond
                          ((and (stringp choice) (string= choice "HAND"))
                           (let ((c (when (and (integerp card-idx-1) (>= card-idx-1 1) (< card-idx-1 (length d)))
                                      (nth card-idx-1 d))))
                             (if (null c)
                                 (return-from api-resolve-effect
                                   (json-error-response "invalid-card" "Pick a prior card from your discard pile (not the Joker just discarded)."
                                                        :browser-id req-browser-id :requested-game-id req-game-id :include-state t))
                                 (progn
                                   (setf (player-discard p) (remove c d :count 1 :test #'eq))
                                   (reset-card-joker c)
                                   (push c (player-hand p))
                                   (setf (game-message game) (format nil "~A returned a discard to hand." (player-name p)))))))
                          ((and (stringp choice) (string= choice "STACK"))
                           (when (or (not (integerp card-idx-1)) (not (integerp card-idx-2))
                                     (< card-idx-1 1) (< card-idx-2 1)
                                     (>= card-idx-1 (length d)) (>= card-idx-2 (length d))
                                     (= card-idx-1 card-idx-2))
                             (return-from api-resolve-effect
                               (json-error-response "invalid-card" "Select 2 different prior cards from your discard pile."
                                                    :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))
                           (let* ((c1 (nth card-idx-1 d))
                                  (c2 (nth card-idx-2 d))
                                  (top-card (first (player-stack p)))
                                  (top-jval (player-joker-val p)))
                             (multiple-value-bind (ok1 fj1 sj1)
                                 (try-joker-stack-pair top-card top-jval c1 c2)
                               (let ((first-c nil) (second-c nil) (first-j nil) (second-j nil))
                                 (if ok1
                                     (setf first-c c1 second-c c2 first-j fj1 second-j sj1)
                                     (multiple-value-bind (ok2 fj2 sj2)
                                         (try-joker-stack-pair top-card top-jval c2 c1)
                                       (if ok2
                                           (setf first-c c2 second-c c1 first-j fj2 second-j sj2)
                                           (return-from api-resolve-effect
                                             (json-error-response "invalid-play"
                                                                  "Those 2 discard cards cannot be played sequentially onto your stack!"
                                                                  :browser-id req-browser-id
                                                                  :requested-game-id req-game-id
                                                                  :include-state t)))))
                                 (setf (player-discard p)
                                       (remove second-c (remove first-c (player-discard p) :count 1 :test #'eq) :count 1 :test #'eq))
                                 (if (string= (card-rank first-c) "JOKER")
                                     (setf (card-joker-as first-c) first-j)
                                     (reset-card-joker first-c))
                                 (push first-c (player-stack p))
                                 (if (string= (card-rank second-c) "JOKER")
                                     (setf (card-joker-as second-c) second-j)
                                     (reset-card-joker second-c))
                                 (push second-c (player-stack p))
                                 (sync-player-top-joker-val p)
                                 (setf (game-message game)
                                       (format nil "~A recovered ~A and ~A to their stack!"
                                               (player-name p)
                                               (if (string= (card-rank first-c) "JOKER")
                                                   (format nil "JOKER (as ~A)" first-j)
                                                   (card-rank first-c))
                                               (if (string= (card-rank second-c) "JOKER")
                                                   (format nil "JOKER (as ~A)" second-j)
                                                   (card-rank second-c))))
                                 (when (string= (card-rank second-c) "ACE")
                                   (setf (game-over game) t)
                                   (setf (game-message game) (format nil "~A Wins!" (player-name p))))))))
                          (t
                           (return-from api-resolve-effect
                             (json-error-response "invalid-choice" "Select 1 card for hand or 2 sequential cards for stack."
                                                  :browser-id req-browser-id :requested-game-id req-game-id :include-state t)))))))
                   (setf (game-effect-state game) nil)
                   (unless (game-over game)
                     (advance-turn game))
                   (save-history game)
                   (json-ok-with-state req-browser-id :requested-game-id req-game-id))))))))))

(define-easy-handler (api-history :uri "/api/history") (browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let ((game (resolve-viewed-game browserId gameId)))
        (if (null game)
            "[]"
            (let ((viewer-id (viewer-player-id-in-game game browserId))
                  (reveal-all (game-over game)))
              (with-output-to-string (stream)
                (with-array (stream)
                  (loop for snap across (game-history game) do
                    (as-array-member (stream)
                      (encode-snapshot-object-for-viewer snap viewer-id reveal-all stream :game-obj game)))))))))))

(define-easy-handler (api-start :uri "/api/start") (playerName cpuCount cpuSpeed cpuLevels cpuAvgLevel browserId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((playerName (or playerName (req-param "playerName")))
        (cpuCount (or cpuCount (req-param "cpuCount")))
        (cpuSpeed (or cpuSpeed (req-param "cpuSpeed")))
        (cpuLevels (or cpuLevels (req-param "cpuLevels")))
        (cpuAvgLevel (or cpuAvgLevel (req-param "cpuAvgLevel")))
        (browserId (or browserId (req-param "browserId"))))
    (bt:with-lock-held (*game-lock*)
      (let* ((cpus (parse-int-clamped cpuCount 1 +max-cpu-count+ 2))
             (levels (parse-cpu-levels-param cpuLevels cpus))
             (avg-level (when (null levels) (parse-avg-level cpuAvgLevel)))
             (spd (or (parse-speed-seconds cpuSpeed) 1.0d0))
             (name (if (non-empty-string-p playerName) (trim-string playerName) "Player 1")))
        (if (non-empty-string-p browserId)
            (multiple-value-bind (member err)
                (upsert-lobby-member name browserId)
              (when err
                (return-from api-start (json-error-response "lobby-join-failed" err)))
              (let ((state (create-and-register-game (list member) cpus spd :cpu-levels levels :cpu-avg-level avg-level)))
                (json-ok-with-state browserId
                                    :extra-alist (list (cons "gameId" (game-id state))))))
            (let ((state (create-and-register-game name cpus spd :cpu-levels levels :cpu-avg-level avg-level)))
              (with-output-to-string (stream)
                (with-object (stream)
                  (encode-object-member "status" "ok" stream)
                  (encode-object-member "gameId" (game-id state) stream)))))))))

(define-easy-handler (api-rematch :uri "/api/rematch") (keepLevels browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((keepLevels (or keepLevels (req-param "keepLevels")))
        (browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (let* ((preserve (and keepLevels (string-equal keepLevels "true")))
             (caller (find-lobby-member-by-browser browserId))
             (game (resolve-viewed-game browserId gameId)))
        (if (null game)
            (json-error-response "no-active-game" "No game found for rematch.")
            (let* ((prev-cpus (remove-if #'player-is-pc (game-players game)))
                   (prev-humans (remove-if-not #'player-is-pc (game-players game)))
                   (spd (game-speed game))
                   (prev-avg (game-cpu-avg-level game))
                   (lvls (when preserve (mapcar #'player-k-level prev-cpus)))
                   (cpu-count (length prev-cpus)))
              (if (<= (length prev-humans) 1)
                  (let* ((humans (if caller (list caller) prev-humans))
                         (new-state (create-and-register-game
                                     humans
                                     (max 1 cpu-count)
                                     spd
                                     :cpu-levels lvls
                                     :cpu-avg-level prev-avg
                                     :start-note (if preserve
                                                     "Rematch with same CPU levels. "
                                                     (format nil "Rematch (~A CPU~P, ~,1Fs speed~A). "
                                                             (max 1 cpu-count) (max 1 cpu-count) spd
                                                             (format-cpu-level-note (max 1 cpu-count) lvls prev-avg))))))
                    (json-ok-with-state browserId
                                        :extra-alist (list (cons "gameStarted" t)
                                                           (cons "gameId" (game-id new-state)))))
                  (if (null caller)
                      (json-error-response "not-registered" "Register first to post a rematch offer.")
                      (let* ((cid (lobby-member-id caller))
                             (prev-human-member-ids
                               (loop for hp in prev-humans
                                     for m = (find-lobby-member-by-browser (player-browser-id hp))
                                     when m collect (lobby-member-id m)))
                             (existing-offer
                               (find-if (lambda (o)
                                          (and (member (offer-creator-id o) prev-human-member-ids :test #'string=)
                                               (not (string= (offer-creator-id o) cid))
                                               (not (member cid (offer-joined-ids o) :test #'string=))
                                               (or (null (offer-target-ids o))
                                                   (member cid (offer-target-ids o) :test #'string=))))
                                        *game-offers*)))
                        (setf (lobby-member-active-game-id caller) nil)
                        (if existing-offer
                            (progn
                              (setf *game-offers*
                                    (remove-if (lambda (o)
                                                 (and (not (eq o existing-offer))
                                                      (string= (offer-creator-id o) cid)))
                                               *game-offers*))
                              (dolist (o *game-offers*)
                                (when (and (not (eq o existing-offer))
                                           (member cid (offer-joined-ids o) :test #'string=))
                                  (setf (offer-joined-ids o) (remove cid (offer-joined-ids o) :test #'string=))))
                              (setf (offer-joined-ids existing-offer)
                                    (append (offer-joined-ids existing-offer) (list cid)))
                              (let ((joined-members (valid-offer-joined-members existing-offer)))
                                (if (>= (length joined-members) (offer-human-seats existing-offer))
                                    (let* ((ecpus (offer-cpu-count existing-offer))
                                           (espd (offer-cpu-speed existing-offer))
                                           (elvls (offer-cpu-levels existing-offer))
                                           (eavg (offer-cpu-avg-level existing-offer)))
                                      (setf *game-offers* (remove existing-offer *game-offers* :test #'eq))
                                      (let ((new-state (create-and-register-game
                                                        joined-members
                                                        ecpus
                                                        espd
                                                        :cpu-levels elvls
                                                        :cpu-avg-level eavg
                                                        :start-note (format nil "Rematch started (~A CPU~P, ~,1Fs speed~A). "
                                                                            ecpus ecpus espd
                                                                            (format-cpu-level-note ecpus elvls eavg)))))
                                        (json-ok-with-state browserId
                                                            :extra-alist (list (cons "gameStarted" t)
                                                                               (cons "gameId" (game-id new-state))))))
                                    (progn
                                      (incf *lobby-version*)
                                      (json-ok-with-state browserId
                                                          :extra-alist (list (cons "gameStarted" nil)
                                                                             (cons "rematchOfferJoined" t)
                                                                             (cons "offerId" (offer-id existing-offer))))))))
                            (progn
                              (remove-member-from-all-offers cid)
                              (let ((offer (make-instance 'game-offer
                                                          :id *next-offer-id*
                                                          :creator-id cid
                                                          :human-seats (max 2 (length prev-humans))
                                                          :joined-ids (list cid)
                                                          :cpu-count cpu-count
                                                          :cpu-speed spd
                                                          :cpu-levels lvls
                                                          :cpu-avg-level prev-avg
                                                          :target-ids (when (> (length prev-human-member-ids) 1)
                                                                        prev-human-member-ids))))
                                (incf *next-offer-id*)
                                (push offer *game-offers*)
                                (setf *game-offers* (sort *game-offers* #'< :key #'offer-id))
                                (incf *lobby-version*)
                                (json-ok-with-state browserId
                                                    :extra-alist (list (cons "gameStarted" nil)
                                                                       (cons "rematchOfferCreated" t)
                                                                       (cons "offerId" (offer-id offer))))))))))))))))

(defun leave-game-for-browser (browser-id requested-game-id)
  (let* ((caller (find-lobby-member-by-browser browser-id))
         (game (resolve-viewed-game browser-id requested-game-id)))
    (cond
      ((null game)
       (when caller
         (setf (lobby-member-active-game-id caller) nil)))
      ((game-over game)
       (when (and caller
                  (non-empty-string-p (lobby-member-active-game-id caller))
                  (string= (lobby-member-active-game-id caller) (game-id game)))
         (setf (lobby-member-active-game-id caller) nil)
         (incf *lobby-version*)))
      (t
       (let ((is-participant (not (null (viewer-player-id-in-game game browser-id)))))
         (when is-participant
           (let ((gid (game-id game)))
             (remhash gid *games*)
             (dolist (m *lobby-players*)
               (when (and (non-empty-string-p (lobby-member-active-game-id m))
                          (string= (lobby-member-active-game-id m) gid))
                 (setf (lobby-member-active-game-id m) nil)))
             (when (eq *game-state* game)
               (setf *game-state* nil))
             (incf *lobby-version*))))))))

(define-easy-handler (api-game-leave :uri "/api/game/leave") (browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (leave-game-for-browser browserId gameId)
      (json-ok-with-state browserId))))

(define-easy-handler (api-quit :uri "/api/quit") (browserId gameId)
  (setf (content-type*) "application/json")
  (setf (header-out :cache-control) "no-store")
  (let ((browserId (or browserId (req-param "browserId")))
        (gameId (or gameId (req-param "gameId"))))
    (bt:with-lock-held (*game-lock*)
      (touch-browser-presence browserId)
      (leave-game-for-browser browserId gameId)
      (json-ok-with-state browserId))))

(define-easy-handler (api-reload :uri "/api/reload") ()
  (setf (content-type*) "application/json")
  (load "server.lisp")
  (encode-json-to-string '((:status . "reloaded"))))

;;; --- In-Memory Gzipped Static Asset Cache & Acceptor ---
(defvar *static-asset-cache* (make-hash-table :test #'equal))

(defun asset-extension (pathname)
  (let ((type (pathname-type pathname)))
    (if type (string-downcase type) "")))

(defun asset-mime-type (ext)
  (cond
    ((string= ext "html") "text/html; charset=utf-8")
    ((string= ext "css")  "text/css; charset=utf-8")
    ((string= ext "js")   "application/javascript; charset=utf-8")
    ((string= ext "svg")  "image/svg+xml")
    ((string= ext "png")  "image/png")
    ((string= ext "bin")  "application/octet-stream")
    ((string= ext "json") "application/json; charset=utf-8")
    (t "application/octet-stream")))

(defun asset-compressible-p (ext)
  (member ext '("html" "css" "js" "svg" "bin" "json") :test #'string=))

(defun read-file-octets (pathname)
  (with-open-file (in pathname :direction :input :element-type '(unsigned-byte 8))
    (let* ((len (file-length in))
           (buf (make-array len :element-type '(unsigned-byte 8))))
      (read-sequence buf in)
      buf)))

(defun ensure-gzip-octets (pathname raw-octets compressible-p)
  (when compressible-p
    (let* ((src-str (namestring pathname))
           (gz-str (concatenate 'string src-str ".gz"))
           (gz-path (pathname gz-str))
           (src-date (or (file-write-date pathname) 0))
           (gz-exists (probe-file gz-path))
           (gz-date (when gz-exists (or (file-write-date gz-path) 0))))
      (when (or (null gz-exists) (< gz-date src-date))
        (ignore-errors
          (uiop:run-program (list "gzip" "-9" "-k" "-f" src-str))))
      (when (probe-file gz-path)
        (let ((gz-octets (read-file-octets gz-path)))
          (when (< (length gz-octets) (length raw-octets))
            gz-octets))))))

(defun collect-public-files (root-dir)
  (let ((results nil))
    (labels ((walk (dir)
               (dolist (entry (uiop:directory-files dir))
                 (push entry results))
               (dolist (sub (uiop:subdirectories dir))
                 (walk sub))))
      (walk root-dir))
    results))

(defun populate-static-asset-cache ()
  (let* ((public-root (truename (merge-pathnames "public/" *default-pathname-defaults*)))
         (root-str (namestring public-root))
         (root-len (length root-str))
         (new-cache (make-hash-table :test #'equal)))
    (dolist (path (collect-public-files public-root))
      (let* ((full-str (namestring (truename path)))
             (ext (asset-extension path)))
        (when (and (not (string= ext "gz"))
                   (>= (length full-str) root-len)
                   (string= root-str (subseq full-str 0 root-len)))
          (let* ((rel (subseq full-str root-len))
                 (uri (concatenate 'string "/" rel))
                 (raw (read-file-octets path))
                 (gz (ensure-gzip-octets path raw (asset-compressible-p ext)))
                 (mtime (or (file-write-date path) 0))
                 (etag (format nil "\"~X-~X\"" (length raw) mtime))
                 (is-html (or (string= uri "/") (string= uri "/index.html")))
                 (entry (list :raw raw
                              :gz gz
                              :mime (asset-mime-type ext)
                              :etag etag
                              :is-html is-html)))
            (setf (gethash uri new-cache) entry)
            (when (string= uri "/index.html")
              (setf (gethash "/" new-cache) entry))))))
    (setf *static-asset-cache* new-cache)))

(defclass aces-acceptor (easy-acceptor)
  ()
  (:default-initargs :access-log-destination nil))

(defmethod acceptor-dispatch-request :around ((acceptor aces-acceptor) request)
  (let ((method (request-method request))
        (path (script-name request)))
    (if (and (member method '(:get :head))
             (not (starts-with-subseq "/api/" path)))
        (let ((entry (gethash path *static-asset-cache*)))
          (if entry
              (let* ((is-html (getf entry :is-html))
                     (qstr (query-string request))
                     (cache-hdr (cond
                                  (is-html "no-cache")
                                  ((or (starts-with-subseq "/images/" path)
                                       (non-empty-string-p qstr))
                                   "public, max-age=31536000, immutable")
                                  (t "public, max-age=86400")))
                     (etag (getf entry :etag))
                     (gz (getf entry :gz))
                     (inm (header-in :if-none-match request)))
                (setf (header-out :cache-control) cache-hdr)
                (setf (header-out :etag) etag)
                (when gz
                  (setf (header-out :vary) "Accept-Encoding"))
                (when (and inm (search etag inm :test #'char=))
                  (setf (return-code*) +http-not-modified+)
                  (abort-request-handler))
                (setf (content-type*) (getf entry :mime))
                (let ((ae (or (header-in :accept-encoding request) "")))
                  (if (and gz (search "gzip" ae :test #'char-equal))
                      (progn
                        (setf (header-out :content-encoding) "gzip")
                        gz)
                      (getf entry :raw))))
              (call-next-method)))
        (call-next-method))))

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
    (populate-static-asset-cache)
    (when *server* (stop *server*))
    (setf *server* (make-instance 'aces-acceptor
                                  :address "0.0.0.0"
                                  :port listen-port
                                  :document-root #P"public/"
                                  :access-log-destination nil))
    (start *server*)
    (ensure-cpu-timer-thread)
    (format t "Server started on 0.0.0.0:~A (~D cached static routes)~%"
            listen-port (hash-table-count *static-asset-cache*))
    (force-output)))

(when *server*
  (populate-static-asset-cache)
  (ensure-cpu-timer-thread))


