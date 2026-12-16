(require "asdf")
(load (merge-pathnames "lbc.lisp" *load-truename*))
(uiop:quit (apply #'lbc:main (uiop:command-line-arguments)))
