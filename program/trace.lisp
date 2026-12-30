;;;; Sends the lines a program runs and the variables they change, for Worlds.
;;;;
;;;; The build compiles main.lisp a second time with compile-traced. Its reader
;;;; notes the line of each list and wraps each top-level form in (traced ...).
;;;; That macro runs SBCL's code walker over the fully expanded form, and puts a
;;;; call to line-started in front of each form read from the file. The conses
;;;; from the file survive macro expansion, so the line table still finds them
;;;; inside loop, dotimes and the student's own macros. After expansion every
;;;; assignment to a variable is a setq, so the walker reports each variable
;;;; after its setq and after the let or function that binds it.

(defpackage :worlds-trace
  (:use :cl)
  (:export :compile-traced :start :finish :error-raised :runtime-error))

(in-package :worlds-trace)

;;; Run time

(defconstant +line-limit+ 10000)

(defvar *line* 0)
(defvar *site* 0)
(defvar *lines-sent* 0)
(defvar *tracing* nil)
(defvar *send* nil)
(defvar *events* nil)

;;; Each function call adds its name and its current line, so an error can list
;;; the calls it happened in.
(defvar *frames* (make-array 16 :adjustable t :fill-pointer 0))

(defun escape (text)
  (with-output-to-string (out)
    (loop for char across text
          do (case char
               (#\Tab (write-string "\\t" out))
               (#\Newline (write-string "\\n" out))
               (#\Return (write-string "\\r" out))
               (#\\ (write-string "\\\\" out))
               (t (write-char char out))))))

(defun send (&rest fields)
  (funcall *send* (format nil (format nil "~~{~~A~~^~C~~}" #\Tab) fields)))

(defun interop-function (name)
  (let* ((package (find-package "INTEROP"))
         (symbol (and package (find-symbol name package))))
    (and symbol (fboundp symbol) (symbol-function symbol))))

;;; The events share the calls pipe with the world's calls. If the interop
;;; library can connect before the program starts, the events go through it, so
;;; they come after program_started and are flushed before each call.
;;; Otherwise each event is written and flushed on its own.
(defun start ()
  (let ((connect (interop-function "CONNECT"))
        (write (interop-function "SEND"))
        (calls (sb-ext:posix-getenv "INTEROP_CALLS")))
    (cond ((and connect write)
           (setf *events* (funcall connect)
                 *send* write))
          (calls
           (let ((stream (open calls :direction :output :if-exists :append :external-format :utf-8)))
             (setf *events* stream
                   *send* (lambda (text) (write-line text stream) (finish-output stream)))))
          (t
           (setf *send* (lambda (text) (declare (ignore text))))))
    (setf *tracing* t
          *standard-output* (make-instance 'line-stream :target *standard-output*))
    (vector-push-extend (cons "(top level)" 0) *frames*)))

(defun finish ()
  (when *events*
    (finish-output *events*)))

;;; Output

;;; Standard output keeps what the program prints until the line changes, a
;;; variable changes, the program calls the world or the program ends. Then it
;;; sends the text with the line that printed it. The text also goes to the
;;; real standard output as before.
(defclass line-stream (sb-gray:fundamental-character-output-stream)
  ((target :initarg :target)
   (buffer :initform (make-string-output-stream))
   (line :initform nil)
   (column :initform 0)))

(defun flush-line-stream (stream)
  (with-slots (buffer line) stream
    (let ((text (get-output-stream-string buffer)))
      (when (plusp (length text))
        (send "@stdout_written" (if (and line (plusp line)) line "") (escape text))))))

(defun flush-stdout ()
  (when (typep *standard-output* 'line-stream)
    (flush-line-stream *standard-output*)))

(defun note-line (stream)
  (with-slots (line) stream
    (unless (eql line *line*)
      (flush-line-stream stream)
      (setf line *line*))))

(defmethod sb-gray:stream-write-char ((stream line-stream) char)
  (note-line stream)
  (with-slots (target buffer column) stream
    (write-char char buffer)
    (write-char char target)
    (setf column (if (char= char #\Newline) 0 (1+ column))))
  char)

(defmethod sb-gray:stream-write-string ((stream line-stream) string &optional (start 0) end)
  (note-line stream)
  (let ((end (or end (length string))))
    (with-slots (target buffer column) stream
      (write-string string buffer :start start :end end)
      (write-string string target :start start :end end)
      (let ((newline (position #\Newline string :start start :end end :from-end t)))
        (setf column (if newline (- end newline 1) (+ column (- end start)))))))
  string)

(defmethod sb-gray:stream-line-column ((stream line-stream))
  (slot-value stream 'column))

(defmethod sb-gray:stream-force-output ((stream line-stream))
  (flush-line-stream stream)
  (force-output (slot-value stream 'target)))

(defmethod sb-gray:stream-finish-output ((stream line-stream))
  (flush-line-stream stream)
  (finish-output (slot-value stream 'target)))

;;; Each form read from the file has a number, in the order of the file. A form
;;; announces its line when the line changes, and when it runs again on the same
;;; line, so each pass of a loop shows, even of a loop written on one line.
;;; A form with no number always announces its line.
(defun line-started (line site)
  (when (or (null site) (/= line *line*) (<= site *site*))
    (flush-stdout)
    (setf *line* line)
    (when *tracing*
      (cond ((< *lines-sent* +line-limit+)
             (incf *lines-sent*)
             (send "@line_started" line))
            (t
             (setf *tracing* nil)
             (send "@lines_stopped" line)))))
  (setf *site* (or site 0)))

(defun show (value)
  (or (ignore-errors
       (let ((*print-length* 20)
             (*print-level* 4)
             (*print-circle* t)
             (*print-case* :downcase)
             (*print-pretty* nil)
             (*print-readably* nil))
         (if (hash-table-p value)
             (format nil "#<hash-table~{ ~S~}>"
                     (loop for key being the hash-keys of value using (hash-value item)
                           for i below 20
                           collect key collect item))
             (prin1-to-string value))))
      "?"))

(defun changed (name value &optional (line *line*))
  (when *tracing*
    (flush-stdout)
    (send "@variable_changed" line (escape (string-downcase (symbol-name name))) (escape (show value))))
  value)

(defun enter (name line)
  (when (plusp (length *frames*))
    (setf (cdr (aref *frames* (1- (length *frames*)))) *line*))
  (setf *line* line)
  (vector-push-extend (cons name line) *frames*))

(defun leave ()
  (when (plusp (length *frames*))
    (vector-pop *frames*)))

;;; Compile time

(defvar *lines* (make-hash-table :test 'eq))
;;; The line each list ends on, for a variable at the end of a body, which
;;; the reader doesn't give a line.
(defvar *end-lines* (make-hash-table :test 'eq))
;;; Only variables named in the student's file are reported, which keeps out
;;; the variables that loop and other macros make.
(defvar *source-symbols* (make-hash-table :test 'eq))
(defvar *depth* 0)

(defun note-symbols (form)
  (cond ((and form (symbolp form) (symbol-package form))
         (setf (gethash form *source-symbols*) t))
        ((consp form)
         (note-symbols (car form))
         (note-symbols (cdr form)))))

(defvar *sites* (make-hash-table :test 'eq))
(defvar *site-count* 0)

;;; Numbers each list read from the file, in the order of the file.
(defun note-sites (form)
  (when (consp form)
    (when (gethash form *lines*)
      (setf (gethash form *sites*) (incf *site-count*)))
    (loop for rest on form
          while (consp rest)
          do (note-sites (car rest)))))

(defun tracing-readtable ()
  (let ((readtable (copy-readtable))
        (read-list (get-macro-character #\()))
    (set-macro-character
     #\(
     (lambda (stream char)
       (let* ((line (when (typep stream 'sb-int:form-tracking-stream)
                      (car (sb-int:line/col-from-charpos stream))))
              (form (let ((*depth* (1+ *depth*)))
                      (funcall read-list stream char))))
         (when (and line (consp form))
           (setf (gethash form *lines*) line
                 (gethash form *end-lines*) (car (sb-int:line/col-from-charpos stream))))
         (if (and (zerop *depth*) (consp form) (not *read-suppress*))
             (progn (note-symbols form) (note-sites form) (list 'traced form))
             form)))
     nil readtable)
    readtable))

(defvar *seen*)
(defvar *defun-line* nil)
(defvar *defun-end-line* nil)

;;; The position after any docstring and declarations at the start of a body.
(defun body-start (body)
  (loop for i from 0
        for (form . rest) on body
        while (or (and (consp form) (eq (car form) 'declare))
                  (and (stringp form) rest))
        finally (return i)))

(defun binding-name (binding)
  (if (consp binding) (car binding) binding))

(defun reports (bindings &optional line)
  (loop for binding in bindings
        for name = (binding-name binding)
        when (and name (symbolp name)
                  (gethash name *source-symbols*)
                  (not (member name lambda-list-keywords))
                  (not (constantp name)))
          collect `(changed ',name ,name
                            ,@(let ((line (or (and (consp binding) (gethash binding *lines*)) line)))
                                (when line (list line))))))

(defun initial-value-p (binding)
  (and (consp binding) (cdr binding) (second binding)))

;;; Lisp puts the closing brackets of a form on its last line. So if a body
;;; ends with a variable or a number after the line of the form before it,
;;; it is on the form's last line, and it is announced there.
(defun announce-last-atom (body end-line start-line)
  (let ((last (car (last body)))
        (before (car (last body 2))))
    (if (and body end-line (atom last) last (not (eq last t))
             (> end-line (if (and (consp before) (not (eq before last)))
                             (gethash before *end-lines* end-line)
                             start-line)))
        (append (butlast body) `((progn (line-started ,end-line nil) ,last)))
        body)))

(defun after-declarations (body forms)
  (let ((n (body-start body)))
    (append (subseq body 0 n) forms (nthcdr n body))))

(defun seen (form)
  (setf (gethash form *seen*) t)
  form)

;;; A method's function is named (sb-pcl::fast-method area (point)).
(defun function-name (name)
  (string-downcase
   (princ-to-string
    (if (and (consp name) (member (symbol-name (car name)) '("FAST-METHOD" "SLOW-METHOD") :test #'string=))
        (second name)
        name))))

;;; (setf (gethash key table) value) changes table, and (incf (car items))
;;; changes items.
(defparameter *place-changers* '((setf . 1) (incf . 1) (decf . 1) (pop . 1) (remf . 1)
                                 (push . 2) (pushnew . 2)))

(defun place-root (place)
  (loop while (consp place)
        do (setf place (if (eq (car place) 'gethash) (third place) (second place))))
  place)

(defun place-reports (form)
  (let ((position (cdr (assoc (car form) *place-changers*))))
    (when (and position (gethash form *lines*))
      (let ((places (if (eq (car form) 'setf)
                        (loop for (place) on (cdr form) by #'cddr collect place)
                        (list (nth position form)))))
        (reports (remove-duplicates
                  (loop for place in places
                        when (consp place)
                          collect (place-root place))))))))

(defun walk (form context env)
  (declare (ignore env))
  (when (or (not (consp form)) (not (eq context :eval)) (gethash form *seen*))
    (return-from walk form))
  (seen form)
  (let* ((line (gethash form *lines*))
         (new (case (car form)
                ((setq)
                 (let ((reports (reports (loop for (name) on (cdr form) by #'cddr collect name))))
                   (if reports
                       `(multiple-value-prog1 ,form ,@reports)
                       form)))
                ((let let*)
                 (when (gethash form *end-lines*)
                   (setf form (seen `(,(car form) ,(second form)
                                      ,@(announce-last-atom (cddr form) (gethash form *end-lines*) line)))))
                 (let ((reports (reports (if line
                                             (second form)
                                             ;; loop binds its variables to nil before their first value.
                                             (remove-if-not #'initial-value-p (second form)))
                                         line)))
                   (if reports
                       (seen `(,(car form) ,(second form) ,@(after-declarations (cddr form) reports)))
                       form)))
                ((sb-int:named-lambda)
                 (destructuring-bind (operator name parameters &rest body) form
                   (let ((n (body-start body))
                         (line (or line *defun-line*)))
                     (setf body (append (subseq body 0 n)
                                        (mapcar (lambda (form)
                                                  (if (and (consp form) (eq (car form) 'block))
                                                      `(block ,(second form)
                                                         ,@(announce-last-atom (cddr form) *defun-end-line* line))
                                                      form))
                                                (nthcdr n body))))
                     (seen `(,operator ,name ,parameters ,@(subseq body 0 n)
                             ;; Binding *line* again brings back the caller's line on return.
                             (let ((*line* *line*) (*site* *site*))
                               (enter ,(function-name name) ,(or line '*line*))
                               ,@(reports parameters line)
                               (unwind-protect (progn ,@(nthcdr n body))
                                 (leave))))))))
                (t
                 (let ((reports (place-reports form)))
                   (if reports
                       `(multiple-value-prog1 ,form ,@reports)
                       form))))))
    (if (and line (not (member (car form) '(declare quote function))))
        `(progn (line-started ,line ,(gethash form *sites*)) ,new)
        new)))

(defparameter *top-level-only* '(in-package defpackage declaim defmacro define-compiler-macro))

(defparameter *definitions* '(defun defmethod defvar defparameter defconstant))

;;; These are announced and left as they are.
(defparameter *declarations* '(defstruct defclass defgeneric define-condition deftype))

(defmacro traced (form &optional defun-line defun-end-line &environment env)
  (cond ((or (atom form) (member (car form) *top-level-only*))
         form)
        ((member (car form) *declarations*)
         (let ((line (gethash form *lines*)))
           (if line `(progn (line-started ,line nil) ,form) form)))
        ((eq (car form) 'progn)
         `(progn ,@(mapcar (lambda (form) `(traced ,form ,defun-line ,defun-end-line)) (cdr form))))
        ;; What runs while the file compiles stays as it is.
        ((eq (car form) 'eval-when)
         (if (intersection (second form) '(:compile-toplevel compile))
             form
             `(eval-when ,(second form)
                ,@(mapcar (lambda (form) `(traced ,form ,defun-line ,defun-end-line)) (cddr form)))))
        ((member (car form) *definitions*)
         ;; compile-file expands these one step, so what they do at compile
         ;; time stays at the top level.
         (let ((line (gethash form *lines*))
               (name (second form)))
           `(progn
              ,@(when line `((line-started ,line nil)))
              (traced ,(macroexpand-1 form env) ,line ,(gethash form *end-lines*))
              ,@(when (and (member (car form) '(defvar defparameter))
                           (symbolp name) (cddr form))
                  `((changed ',name (symbol-value ',name) ,@(when line (list line))))))))
        (t
         (let ((*seen* (make-hash-table :test 'eq))
               (*defun-line* defun-line)
               (*defun-end-line* defun-end-line))
           (sb-walker:walk-form form env #'walk)))))

(defun compile-traced (file output)
  (clrhash *lines*)
  (clrhash *end-lines*)
  (clrhash *sites*)
  (setf *site-count* 0)
  (clrhash *source-symbols*)
  (let ((*readtable* (tracing-readtable)))
    (compile-file file :output-file output :verbose nil :print nil)))

;;; Errors

;;; The build and an untraced run send errors on the calls pipe with no
;;; interop library connected.
(defun ensure-events ()
  (unless *send*
    (let ((calls (sb-ext:posix-getenv "INTEROP_CALLS")))
      (if calls
          (let ((stream (open calls :direction :output :if-exists :append :external-format :utf-8)))
            (setf *events* stream
                  *send* (lambda (text) (write-line text stream) (finish-output stream))))
          (setf *send* (lambda (text) (declare (ignore text))))))))

;;; Fields after the message come in pairs of a name and a value, such as
;;; "start_column" 3.
(defun error-raised (kind line type message &rest fields)
  (ensure-events)
  (apply #'send "@error_raised" kind (or line "") (escape type) (escape message)
         (mapcar (lambda (field) (if (stringp field) (escape field) field)) fields)))

;;; A traced run knows the line and the calls the error happened in. The first
;;; frame is the top level, which has no function name.
(defun runtime-error (condition message)
  (flush-stdout)
  (let ((traced (plusp (length *frames*))))
    (error-raised "runtime" (when traced *line*) (princ-to-string (type-of condition)) message)
    (when traced
      (setf (cdr (aref *frames* (1- (length *frames*)))) *line*)
      (loop for i from (1- (length *frames*)) downto 0
            for (name . line) = (aref *frames* i)
            do (send "@error_frame_added" line "main.lisp" (if (zerop i) "" name))))))
