;;;; Builds and runs a program: main.lisp and the other Lisp files in its folder.

(defpackage :program
  (:use :cl)
  (:export :build :run))

(in-package :program)

(defun main-p (file)
  (string= (pathname-name file) "main"))

;;; The main file comes last, after the other files in name order.
(defun files (folder type)
  (let ((files (sort (directory (make-pathname :name :wild :type type :defaults folder))
                     #'string< :key #'namestring)))
    (append (remove-if #'main-p files) (remove-if-not #'main-p files))))

;;; Nothing in the program's code can catch this or run after it.
(defun stop (code)
  (finish-output *standard-output*)
  (finish-output *error-output*)
  (sb-ext:exit :code code :abort t))

(defun message (condition)
  (let ((words (uiop:split-string (princ-to-string condition) :separator '(#\Space #\Newline))))
    (format nil "~{~A~^ ~}" (remove "" words :test #'string=))))

;;; The compiler's messages show the form and not its line.
;;; So the reader notes the line that each list starts on.
(defvar *lines* (make-hash-table :test 'eq))

(defun line-noting-readtable ()
  (let ((readtable (copy-readtable))
        (read-list (get-macro-character #\()))
    (set-macro-character
     #\(
     (lambda (stream char)
       (let ((line (car (sb-int:line/col-from-charpos stream)))
             (form (funcall read-list stream char)))
         (when (consp form)
           (setf (gethash form *lines*) line))
         form))
     nil readtable)
    readtable))

;;; The form the compiler was working on may be one that a macro made. In that
;;; case this is the line of the nearest list around it that was read from the file.
(defun context-line (context)
  (or (gethash (sb-c::compiler-error-context-original-form context) *lines*)
      (let* ((path (reverse (sb-c::compiler-error-context-original-source-path context)))
             (forms (sb-c::file-info-forms (sb-c::source-info-file-info sb-c::*source-info*)))
             (form (aref forms (first path)))
             (line (gethash form *lines*)))
        (dolist (index (rest path) line)
          (setf form (nth index form)
                line (gethash form *lines* line))))))

(defun condition-line (condition)
  (let ((inner (if (typep condition 'sb-int:encapsulated-condition)
                   (sb-int:encapsulated-condition condition)
                   condition))
        (context (sb-c::find-error-context nil)))
    (cond ((typep inner 'sb-c::input-error-in-compile-file)
           (car (sb-c::input-error-in-compile-file-line/col inner)))
          (context
           (context-line context)))))

(defun report (file condition stream)
  (format stream "~A:~@[~D:~] ~A~%"
          (file-namestring file) (ignore-errors (condition-line condition)) (message condition)))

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

(defun build ()
  (let* ((folder (uiop:getcwd))
         (*default-pathname-defaults* folder)
         (*package* (find-package :cl-user)))
    (dolist (file (files folder "lisp"))
      (multiple-value-bind (fasl warnings-p failure-p) (build-file file)
        (declare (ignore warnings-p))
        (when (or failure-p (null fasl))
          (fail file))
        (unless (main-p file)
          (load fasl))))
    (stop 0)))

(defun run ()
  (let* ((folder (uiop:getcwd))
         (*default-pathname-defaults* folder)
         (*package* (find-package :cl-user)))
    (handler-bind ((serious-condition
                     (lambda (condition)
                       (format *error-output* "~A: ~A~%" (type-of condition) (message condition))
                       (stop 1))))
      (dolist (file (files folder "fasl"))
        (load file)))
    (stop 0)))
