(ql:quickload :cl-json)
(format t "RESULT: ~S~%" (json:decode-json-from-string "{\"targetId\": \"cpu1\", \"cardIdx\": 1, \"keepIdx\": 0, \"cardIdx1\": 2}"))
