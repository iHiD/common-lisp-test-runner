(defpackage :interop
  (:use :cl)
  (:export :exec :call :define-call :line :connect :send))

(in-package :interop)

(defvar *pipes* nil)
(defvar *lock* (sb-thread:make-mutex :name "interop"))

(defun text (value)
  (typecase value
    (string value)
    (integer (format nil "~D" value))
    (real (format nil "~F" value))
    (null "false")
    ((eql t) "true")
    (t (princ-to-string value))))

(defun stop (code)
  (finish-output *standard-output*)
  (when *pipes*
    (finish-output (car *pipes*)))
  (finish-output *error-output*)
  ;; With :abort, no cleanup form or handler in the program's code runs.
  (sb-ext:exit :code code :abort t))

(defun request (name line args)
  (finish-output *standard-output*)
  (destructuring-bind (calls . replies) *pipes*
    (format calls "~A~C~D~{~C~A~}~%" name #\Tab line
            (loop for arg in args collect #\Tab collect (text arg)))
    (finish-output calls)
    (let* ((reply (or (read-line replies nil) ""))
           (tab (position #\Tab reply))
           (status (subseq reply 0 tab)))
      (cond ((string= status "ok") (if tab (subseq reply (1+ tab)) ""))
            ((string= status "done") (stop 0))
            (t (stop 1))))))

;;; Loading this file runs no code, because the build loads it too.
;;; So the first call opens the pipes and sends program_started.
;;; A runner that sends its own events calls connect before the program
;;; starts, and writes each event with send. It gets the calls stream back,
;;; and each call flushes it.
(defun connect ()
  (sb-thread:with-recursive-lock (*lock*)
    (unless *pipes*
      (setf *pipes*
            (cons (open (sb-ext:posix-getenv "INTEROP_CALLS")
                        :direction :output :if-exists :overwrite :external-format :utf-8)
                  (open (sb-ext:posix-getenv "INTEROP_REPLIES") :external-format :utf-8)))
      (request "program_started" 0 nil))
    (car *pipes*)))

(defun send (text)
  (sb-thread:with-recursive-lock (*lock*)
    (write-line text (connect))))

(defun exec (name line &rest args)
  (sb-thread:with-recursive-lock (*lock*)
    (connect)
    (request name line args)))

(defun call (name line returns &rest args)
  (let ((reply (apply #'exec name line args)))
    (ecase returns
      (:number (parse-integer reply))
      (:boolean (string= reply "true"))
      (:string reply)
      ((nil) (values)))))

;;; A function can't see the line of the code that called it. So the reader
;;; notes the line that each list starts on, and each of a world's functions
;;; has a compiler macro that looks up the line of the call it is compiling.
(defvar *lines* (make-hash-table :test 'eq :weakness :key :synchronized t))

(defun line (form)
  (gethash form *lines* 0))

(let ((read-list (get-macro-character #\( nil)))
  (set-macro-character
   #\(
   (lambda (stream char)
     (let ((line (when (typep stream 'sb-int:form-tracking-stream)
                   (car (sb-int:line/col-from-charpos stream))))
           (form (funcall read-list stream char)))
       (when (and line (consp form))
         (setf (gethash form *lines*) line))
       form))))

(defmacro define-call (function name (&rest args) &optional returns)
  `(progn
     (defun ,function ,args
       (call ,name 0 ,returns ,@args))
     (define-compiler-macro ,function (&whole form ,@args)
       (list 'call ,name (line form) ,returns ,@args))))
