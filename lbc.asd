(defsystem "lbc"
  :version "0.1.0"
  :author "conao"
  :license "Apache-2.0"
  :description "Brainfuck to LLVM IR compiler"
  :components ((:module "src" :components ((:file "lbc"))))
  :in-order-to ((test-op (test-op "lbc-test"))))
