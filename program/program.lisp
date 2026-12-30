;;;; Builds and runs a program: main.lisp and the other Lisp files in its folder.

;;; The image compiles both files, so this loads trace.fasl after program.fasl
;;; and trace.lisp after program.lisp.
(load (merge-pathnames "trace" *load-truename*))

(defpackage :program
  (:use :cl)
  (:export :build :run))

(in-package :program)

(defun main-p (file)
  (string= (pathname-name file) "main"))

;;; The build also compiles main.lisp with the tracer, to this file.
(defun traced-p (file)
  (string= (pathname-name file) "main-traced"))

;;; The main file comes last, after the other files in name order.
(defun files (folder type)
  (let ((files (sort (directory (make-pathname :name :wild :type type :defaults folder))
                     #'string< :key #'namestring)))
    (setf files (remove-if #'traced-p files))
    (append (remove-if #'main-p files) (remove-if-not #'main-p files))))

;;; Nothing in the program's code can catch this or run after it.
(defun stop (code)
  (finish-output *standard-output*)
  (worlds-trace:finish)
  (finish-output *error-output*)
  (sb-ext:exit :code code :abort t))

(defun message (condition)
  (let ((words (uiop:split-string (princ-to-string condition) :separator '(#\Space #\Newline))))
    (format nil "~{~A~^ ~}" (remove "" words :test #'string=))))

;;; The compiler's messages show the form and not its line.
;;; So the reader notes the line and column that each list starts on.
(defvar *lines* (make-hash-table :test 'eq))
(defvar *columns* (make-hash-table :test 'eq))

(defun line-noting-readtable ()
  (let ((readtable (copy-readtable))
        (read-list (get-macro-character #\()))
    (set-macro-character
     #\(
     (lambda (stream char)
       (let ((line/col (sb-int:line/col-from-charpos stream))
             (form (funcall read-list stream char)))
         (when (consp form)
           (setf (gethash form *lines*) (car line/col)
                 (gethash form *columns*) (cdr line/col)))
         form))
     nil readtable)
    readtable))

;;; The form the compiler was working on may be one that a macro made. In that
;;; case this is the nearest list around it that was read from the file.
(defun context-form (context)
  (let ((original (sb-c::compiler-error-context-original-form context)))
    (if (gethash original *lines*)
        original
        (let* ((path (reverse (sb-c::compiler-error-context-original-source-path context)))
               (forms (sb-c::file-info-forms (sb-c::source-info-file-info sb-c::*source-info*)))
               (form (aref forms (first path)))
               (found (and (gethash form *lines*) form)))
          (dolist (index (rest path) found)
            (setf form (nth index form))
            (when (gethash form *lines*)
              (setf found form)))))))

(defun inner-condition (condition)
  (loop while (typep condition 'sb-int:encapsulated-condition)
        do (setf condition (sb-int:encapsulated-condition condition)))
  condition)

;;; A reader error's own text names the stream, and so the folder.
(defun error-message (condition)
  (typecase condition
    (end-of-file "end of file")
    (simple-condition
     (message (make-condition 'simple-error
                              :format-control (simple-condition-format-control condition)
                              :format-arguments (simple-condition-format-arguments condition))))
    (t (message condition))))

;;; The condition that the build reports for a reader error wraps an
;;; input-error-in-compile-file, which wraps the reader's error.
(defun input-error (condition)
  (loop while (typep condition 'sb-int:encapsulated-condition)
        when (typep condition 'sb-c::input-error-in-compile-file)
          return condition
        do (setf condition (sb-int:encapsulated-condition condition))))

;;; The line, and the column counted from 1.
(defun condition-line/column (condition)
  (let ((context (sb-c::find-error-context nil))
        (input-error (input-error condition)))
    (cond ((and input-error (car (sb-c::input-error-in-compile-file-line/col input-error)))
           (let ((line/col (sb-c::input-error-in-compile-file-line/col input-error)))
             (values (car line/col) (1+ (cdr line/col)))))
          ;; The reader has just read the character it stopped at.
          ((typep (inner-condition condition) 'stream-error)
           (let ((line/col (sb-int:line/col-from-charpos (stream-error-stream (inner-condition condition)))))
             (values (car line/col) (cdr line/col))))
          (context
           (let ((form (context-form context)))
             (values (gethash form *lines*)
                     (let ((column (gethash form *columns*)))
                       (when column (1+ column)))))))))

(defun syntax-error-p (condition)
  (or (input-error condition)
      (typep (inner-condition condition) '(or reader-error end-of-file))))

;;; A style warning, such as a call to a function that is never defined, lets
;;; the build pass, so it isn't sent as an error.
(defun report (file condition stream)
  (multiple-value-bind (line column) (handler-case (condition-line/column condition)
                                       (error () (values nil nil)))
    (let ((raw (format nil "~A:~@[~D:~] ~A" (file-namestring file) line (message condition))))
      (write-line raw stream)
      (unless (typep condition 'style-warning)
        (apply #'worlds-trace:error-raised
               (if (syntax-error-p condition) "syntax" "compile")
               line
               (princ-to-string (type-of (inner-condition condition)))
               (error-message (inner-condition condition))
               "file" (file-namestring file)
               (append (when column (list "start_column" column))
                       (list "raw" raw)))))))

(defun fail (file)
  (uiop:delete-file-if-exists (compile-file-pathname file))
  (stop 1))

(defun build-file (file)
  (let ((errors *error-output*))
    (handler-bind (((or warning sb-c:compiler-error)
                     (lambda (condition) (report file condition errors)))
                   (error
                     (lambda (condition) (report file condition errors) (fail file))))
      (let ((*readtable* (line-noting-readtable))
            ;; Each condition is already reported above, with its line.
            (*error-output* (make-broadcast-stream)))
        (compile-file file :verbose nil :print nil)))))

;;; If the traced copy fails to build, the program runs untraced.
(defun build-traced (file)
  (let ((output (make-pathname :name "main-traced" :type "fasl" :defaults file)))
    (unless (ignore-errors
             (let ((*error-output* (make-broadcast-stream))
                   (*standard-output* (make-broadcast-stream)))
               (handler-bind ((warning #'muffle-warning))
                 (multiple-value-bind (fasl warnings-p failure-p)
                     (worlds-trace:compile-traced file output)
                   (declare (ignore warnings-p))
                   (and fasl (not failure-p))))))
      (uiop:delete-file-if-exists output))))

(defun build ()
  (let* ((folder (uiop:getcwd))
         (*default-pathname-defaults* folder)
         (*package* (find-package :cl-user)))
    (dolist (file (files folder "lisp"))
      (multiple-value-bind (fasl warnings-p failure-p) (build-file file)
        (declare (ignore warnings-p))
        (when (or failure-p (null fasl))
          (fail file))
        (if (main-p file)
            (build-traced file)
            (load fasl))))
    (stop 0)))

(defun run ()
  (let* ((folder (uiop:getcwd))
         (*default-pathname-defaults* folder)
         (*package* (find-package :cl-user)))
    (handler-bind ((serious-condition
                     (lambda (condition)
                       (format *error-output* "~A: ~A~%" (type-of condition) (message condition))
                       (worlds-trace:runtime-error condition (message condition))
                       (stop 1))))
      (dolist (file (files folder "fasl"))
        (let ((traced (make-pathname :name "main-traced" :defaults file)))
          (cond ((and (main-p file) (probe-file traced))
                 (worlds-trace:start)
                 (load traced))
                (t
                 (load file))))))
    (stop 0)))
