(defsystem "lbc-test"
  :depends-on ("lbc")
  :components ((:module "tests" :components ((:file "lbc"))))
  :perform (test-op (op system)
             (declare (ignore op system))
             (symbol-call :lbc-test :run-tests)))
