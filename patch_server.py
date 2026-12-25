import re

with open("server.lisp", "r") as f:
    content = f.read()

func = """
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
"""

if "defun top-four-in-order-p" not in content:
    content = content.replace(";;; --- CPU Logic ---", func + "\n\n;;; --- CPU Logic ---")

content = content.replace(
    '(if (>= (length (player-stack opp)) 4)',
    '(if (top-four-in-order-p (player-stack opp))'
)

content = content.replace(
    '(when (and (string= choice "STACK") (>= (length (player-stack target-p)) 4))',
    '(when (and (string= choice "STACK") (top-four-in-order-p (player-stack target-p)))'
)

with open("server.lisp", "w") as f:
    f.write(content)
