;;;; PRAXO-CORE bridge wrapper for Common Lisp (SBCL).

(defun read-all (stream)
  (with-output-to-string (result)
    (loop for character = (read-char stream nil nil)
          while character
          do (write-char character result))))

(defun forward-lines (from to)
  (loop for line = (read-line from nil :eof)
        until (eq line :eof)
        do (write-line line to)
           (finish-output to)))

(defun fail (message)
  (format *error-output* "~A~%" message)
  (finish-output *error-output*)
  (sb-ext:exit :code 1))

(defun main ()
  (let* ((binary (sb-ext:posix-getenv "PRAXO_BRIDGE_BIN"))
         (arguments (cdr sb-ext:*posix-argv*))
         (command (if (and binary (plusp (length binary)))
                      (list binary)
                      (list "go" "-C" "language/go" "run" "./cmd/praxo-bridge")))
         process)
    (handler-case
        (setf process
              (sb-ext:run-program (first command)
                                  (append (rest command) arguments)
                                  :input :stream
                                  :output :stream
                                  :error :stream
                                  :wait nil
                                  :external-format :utf-8))
      (error (condition)
        (fail (format nil "Cannot start praxo-bridge: ~A" condition))))
    (handler-case
        (with-open-stream (input (sb-ext:process-input process))
          (loop for character = (read-char *standard-input* nil nil)
                while character
                do (write-char character input))
          (finish-output input))
      (error (condition)
        (sb-ext:process-kill process 1)
        (fail (format nil "Cannot forward input: ~A" condition))))
    (handler-case
        (progn
          (forward-lines (sb-ext:process-output process) *standard-output*)
          (forward-lines (sb-ext:process-error process) *error-output*))
      (error (condition)
        (sb-ext:process-kill process 1)
        (fail (format nil "Cannot forward output: ~A" condition))))
    (sb-ext:process-wait process)
    (sb-ext:exit :code (or (sb-ext:process-exit-code process) 1))))

(main)
