import json

log_path = "/Users/chang/.gemini/antigravity/brain/e21efbfd-6c2b-4562-a8ab-09556740e5fa/.system_generated/logs/transcript_full.jsonl"
with open(log_path, "r") as f:
    for line in f:
        data = json.loads(line)
        if data.get("type") == "VIEW_FILE" and "cpu.lisp" in data.get("content", ""):
            content = data["content"]
            lines = content.split("\n")
            # find where code starts (after "The following code has been modified...")
            start_idx = 0
            for i, l in enumerate(lines):
                if l.startswith("1: "):
                    start_idx = i
                    break
            
            code_lines = []
            for l in lines[start_idx:]:
                if ": " in l:
                    code_lines.append(l.split(": ", 1)[1])
                else:
                    break
            
            original_code = "\n".join(code_lines)
            
            # Now let's inject our validation functions
            validation_code = """
;; === GAME RULES VALIDATION (LISP) ===

(defun validate-start-card (card-rank)
  "When game starts, Ace and Joker are invalid."
  (not (or (string= card-rank "ACE") (string= card-rank "JOKER"))))

(defun validate-joker-choice (joker-val-rank top-card-rank joker-stack-value)
  "Validates a chosen rank for a Joker on the stack."
  (if (or (string= joker-val-rank "TWO")
          (string= joker-val-rank "ACE")
          (string= joker-val-rank "KING")
          (string= joker-val-rank "JOKER"))
      "false"
      (if top-card-rank
          (let* ((below-rank top-card-rank)
                 (below-ord (get-rank-ordinal below-rank)))
             (when (string= top-card-rank "JOKER")
               (if joker-stack-value
                   (setf below-ord (get-rank-ordinal joker-stack-value))
                   (return-from validate-joker-choice "true"))) 
             (let ((diff (abs (- (get-rank-ordinal joker-val-rank) below-ord))))
               (if (= diff 1) "true" "false")))
          "true")))

(defun validate-sequence (top-rank card-rank joker-stack-value)
  "Returns 'true' if the card can be played on the top card, 'false' otherwise."
  (cond
    ((string= top-rank "ACE") "false") 
    ((string= card-rank "JOKER") "true") 
    ((string= top-rank "JOKER")
     (if joker-stack-value
         (let ((j-ord (get-rank-ordinal joker-stack-value))
               (c-ord (get-rank-ordinal card-rank)))
           (if (or (= (abs (- j-ord c-ord)) 1)
                   (and (= j-ord 0) (= c-ord 12))) 
               "true"
               "false"))
         "true")) 
    (t
     (let ((t-ord (get-rank-ordinal top-rank))
           (c-ord (get-rank-ordinal card-rank)))
       (if (or (= (abs (- t-ord c-ord)) 1)
               (and (= t-ord 0) (= c-ord 12))) 
           "true"
           "false")))))

(defun validate-stack-play-java (top-rank card-rank joker-value)
  "Entry point for Java to validate a sequence."
  (if (or (null top-rank) (string= top-rank "null") (string= top-rank ""))
      (if (validate-start-card card-rank) "true" "false")
      (validate-sequence top-rank card-rank (if (or (null joker-value) (string= joker-value "null") (string= joker-value "")) nil joker-value))))
"""
            
            with open("src/main/resources/cpu.lisp", "w") as out:
                # We can replace the original is-sequence-valid with our new stuff
                out.write(original_code + "\n" + validation_code)
            
            print("Successfully recovered cpu.lisp and injected validation code.")
            break
