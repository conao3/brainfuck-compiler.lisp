(defpackage #:lbc
  (:use #:cl)
  (:export #:compile-stream #:main
           #:syntax-error #:error-source #:error-line #:error-column
           #:error-instruction))
(in-package #:lbc)

(defconstant +tape-size+ 30000)

(define-condition syntax-error (error)
  ((source :initarg :source :reader error-source)
   (line :initarg :line :reader error-line)
   (column :initarg :column :reader error-column)
   (instruction :initarg :instruction :reader error-instruction))
  (:report (lambda (condition stream)
             (format stream "~@[~A:~]~D:~D: unmatched '~A'"
                     (error-source condition) (error-line condition)
                     (error-column condition) (error-instruction condition)))))

(defun read-instructions (stream source-name input-enabled)
  (let ((instructions (make-array 0 :element-type 'character
                                    :adjustable t :fill-pointer 0))
        (opens nil)
        (line 1)
        (column 1))
    (flet ((unmatched (instruction line column)
             (error 'syntax-error :source source-name :line line
                                  :column column :instruction instruction)))
      (loop for instruction = (read-char stream nil)
            while instruction
            do (case instruction
                 (#\[
                  (push (cons line column) opens)
                  (vector-push-extend instruction instructions))
                 (#\]
                  (unless opens (unmatched instruction line column))
                  (pop opens)
                  (vector-push-extend instruction instructions))
                 (#\,
                  (when input-enabled
                    (vector-push-extend instruction instructions)))
                 ((#\> #\< #\+ #\- #\.)
                  (vector-push-extend instruction instructions)))
               (if (char= instruction #\Newline)
                   (setf line (1+ line) column 1)
                   (incf column)))
      (when opens
        (unmatched #\[ (caar opens) (cdar opens))))
    instructions))

(defun emit-program (instructions stream)
  (let ((next-id 0)
        (loops nil)
        (moves-p nil)
        (reads-p nil))
    (labels ((emit (control &rest args)
               (apply #'format stream control args))
             (id () (incf next-id))
             (position-id ()
               (let ((position (id)))
                 (emit "  %v~D = load i32, i32* %position, align 4~%" position)
                 position))
             (current-cell ()
               (let ((position (position-id))
                     (address (id)))
                 (emit "  %v~D = getelementptr inbounds [~D x i8], [~D x i8]* @tape, i32 0, i32 %v~D~%"
                       address +tape-size+ +tape-size+ position)
                 address))
             (load-cell (address)
               (let ((byte (id)))
                 (emit "  %v~D = load i8, i8* %v~D, align 1~%" byte address)
                 byte))
             (store-cell (address byte)
               (emit "  store i8 %v~D, i8* %v~D, align 1~%" byte address))
             (move (delta)
               (let ((position (position-id))
                     (next (id))
                     (valid (id)))
                 (setf moves-p t)
                 (emit "  %v~D = add i32 %v~D, ~D~%" next position delta)
                 ;; Unsigned comparison also rejects negative positions.
                 (emit "  %v~D = icmp ult i32 %v~D, ~D~%" valid next +tape-size+)
                 (emit "  br i1 %v~D, label %move_ok~D, label %tape_error~%" valid valid)
                 (emit "move_ok~D:~%" valid)
                 (emit "  store i32 %v~D, i32* %position, align 4~%" next)))
             (add-byte (delta)
               (let* ((address (current-cell))
                      (old (load-cell address))
                      (new (id)))
                 (emit "  %v~D = add i8 %v~D, ~D~%" new old delta)
                 (store-cell address new)))
             (output-byte ()
               (let ((byte (load-cell (current-cell)))
                     (argument (id)))
                 (emit "  %v~D = zext i8 %v~D to i32~%" argument byte)
                 (emit "  call i32 @putchar(i32 %v~D)~%" argument)))
             (input-byte ()
               (let ((address (current-cell))
                     (value (id))
                     (eof (id))
                     (byte (id))
                     (result (id)))
                 (setf reads-p t)
                 (emit "  %v~D = call i32 @getchar()~%" value)
                 (emit "  %v~D = icmp slt i32 %v~D, 0~%" eof value)
                 (emit "  %v~D = trunc i32 %v~D to i8~%" byte value)
                 (emit "  %v~D = select i1 %v~D, i8 0, i8 %v~D~%" result eof byte)
                 (store-cell address result)))
             (start-loop ()
               (let ((label (id)))
                 (push label loops)
                 (emit "  br label %while_cond~D~%" label)
                 (emit "while_cond~D:~%" label)
                 (let ((byte (load-cell (current-cell)))
                       (test (id)))
                   (emit "  %v~D = icmp ne i8 %v~D, 0~%" test byte)
                   (emit "  br i1 %v~D, label %while_body~D, label %while_end~D~%"
                         test label label)
                   (emit "while_body~D:~%" label))))
             (end-loop ()
               (let ((label (pop loops)))
                 (emit "  br label %while_cond~D~%" label)
                 (emit "while_end~D:~%" label))))
      (emit "@tape = internal global [~D x i8] zeroinitializer, align 1~%~%" +tape-size+)
      (emit "define i32 @main() {~%entry:~%")
      (emit "  %position = alloca i32, align 4~%")
      (emit "  store i32 0, i32* %position, align 4~%")
      (loop for instruction across instructions
            do (ecase instruction
                 (#\> (move 1))
                 (#\< (move -1))
                 (#\+ (add-byte 1))
                 (#\- (add-byte -1))
                 (#\. (output-byte))
                 (#\, (input-byte))
                 (#\[ (start-loop))
                 (#\] (end-loop))))
      (emit "  ret i32 0~%")
      (when moves-p
        (emit "tape_error:~%  ret i32 1~%"))
      (emit "}~%~%declare i32 @putchar(i32)~%")
      (when reads-p
        (emit "declare i32 @getchar()~%")))))

(defun compile-stream (input output &key source-name input-enabled)
  "Read Brainfuck from INPUT and write LLVM IR to OUTPUT.
SOURCE-NAME is an optional label for syntax errors. With INPUT-ENABLED,
compile commas as byte input; otherwise ignore them for compatibility.
Malformed brackets signal SYNTAX-ERROR before any IR is written."
  (emit-program (read-instructions input source-name input-enabled) output))

(defparameter *usage*
  "Usage: lbc.ros [--input] [--] SOURCE
       lbc.ros --help

Compile a Brainfuck file to LLVM IR on standard output.
Use - as SOURCE to read the program from standard input.
With --input, ',' reads a byte at runtime and stores zero at EOF.")

(defun main (&rest argv)
  "Run the compiler CLI and return a process status code."
  (let (source input-enabled (options-p t))
    (flet ((usage-error (control &rest args)
             (format *error-output* "lbc: ~?~%~A~%" control args *usage*)
             (return-from main 2)))
      (dolist (arg argv)
        (cond
          ((and options-p (string= arg "--")) (setf options-p nil))
          ((and options-p (member arg '("-h" "--help") :test #'string=))
           (write-line *usage*)
           (return-from main 0))
          ((and options-p (string= arg "--input")) (setf input-enabled t))
          ((and options-p (< 1 (length arg)) (char= (char arg 0) #\-))
           (usage-error "unknown option ~S" arg))
          (source (usage-error "expected a single source file"))
          (t (setf source arg))))
      (unless source (usage-error "missing source file"))
      (handler-case
          (progn
            (if (string= source "-")
                (compile-stream *standard-input* *standard-output*
                                :source-name "<stdin>" :input-enabled input-enabled)
                (with-open-file (input source)
                  (compile-stream input *standard-output*
                                  :source-name source :input-enabled input-enabled)))
            (finish-output)
            0)
        ((or syntax-error file-error stream-error) (condition)
          (format *error-output* "lbc: ~A~%" condition)
          1)))))
