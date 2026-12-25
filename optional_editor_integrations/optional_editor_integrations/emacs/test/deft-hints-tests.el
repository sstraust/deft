;;; deft-hints-tests.el --- tests for deft-hints -*- lexical-binding: t; -*-
;;
;; Run from the emacs/ directory:
;;
;;   emacs -Q --batch -L . -l test/deft-hints-tests.el -f ert-run-tests-batch-and-exit
;;
;; test/fixtures is the same in the Vim and VS Code integrations:
;;   project/       a small project that uses deft
;;   expected/      NAME.dump is what must be drawn for a file (see
;;                  test/dump.el); NAME.view is the same in a readable form
;;   cursors.tsv    the constructor hint for a cursor position
;;
;; The buffers are in the major mode of their file name: one of
;; clojure-mode's when it is installed (package.el), else
;; `fundamental-mode'.  The analysis does not depend on the major mode.

(require 'ert)
(require 'ert-x)
(require 'cl-lib)
(require 'package)
(package-initialize)
(require 'clojure-mode nil t)

(defconst deft-hints-test-dir (file-name-directory (or load-file-name buffer-file-name)))
(add-to-list 'load-path (expand-file-name ".." deft-hints-test-dir))
(require 'deft-hints)
(load (expand-file-name "dump.el" deft-hints-test-dir) nil t)

(defconst deft-hints-test-fixtures (expand-file-name "fixtures/" deft-hints-test-dir))
(defconst deft-hints-test-project (expand-file-name "project/" deft-hints-test-fixtures))
(defconst deft-hints-test-sources
  '("src/shapes/core.clj" "src/shapes/geo.clj" "src/shapes/draw.cljc" "src/shapes/unicode.cljc"
    "src/shapes/app.cljs" "src/shapes/typing.clj" "src/shapes/spec_examples.clj"
    "test/shapes/core_test.clj"
    "src/shapes/edge_cases.clj" "src/shapes/screen.cljs" "modules/extra/src/shapes/extra.clj"))

(defun deft-hints-test-expected (rel)
  "The expected dump lines of fixture REL."
  (split-string (deft-hints-dump-read
                 (expand-file-name (concat "expected/" (string-replace "/" "_" rel) ".dump")
                                   deft-hints-test-fixtures))
                "\n" t))

;;; The analysis

(ert-deftest deft-hints-test-expected-output ()
  "Each fixture is analysed as its expected file says."
  (dolist (rel deft-hints-test-sources)
    (let ((file (expand-file-name rel deft-hints-test-project)))
      (should (equal (cons rel (deft-hints-dump (deft-hints-dump-read file) file nil))
                     (cons rel (deft-hints-test-expected rel)))))))

(ert-deftest deft-hints-test-constructor-hints ()
  "The constructor hint for each cursor position of cursors.tsv."
  (dolist (line (split-string (deft-hints-dump-read (expand-file-name "cursors.tsv" deft-hints-test-fixtures))
                              "\n" t))
    (unless (string-prefix-p "#" line)
      (pcase-let* ((`(,rel ,needle ,expected) (split-string line "\t"))
                   (file (expand-file-name rel deft-hints-test-project))
                   (text (deft-hints-dump-read file))
                   (at (string-search needle text)))
        (should at)
        (should (equal (list rel needle
                             (seq-filter (lambda (l) (string-prefix-p "ctor " l))
                                         (deft-hints-dump text file (+ at (length needle)))))
                       (list rel needle (and (not (equal expected "none")) (list expected)))))))))

(ert-deftest deft-hints-test-reader ()
  "The reader on literals, prefixes and unbalanced text."
  (dolist (case '(("(a #_ ^:x b c)" . "(list a c)")
                  ("(defnt ^:private ^{:a 1} foo [x])" . "(list defnt foo (vec x))")
                  ("'a `b #'c ~d ~@e @f" . "'a 'b 'c d e f")
                  ("#(% 1) #{1} #?(:clj 1) #?@(:cljs [2]) #:a{:b 1} #::c{:d 1} #js [1] #inst \"x\" ##Inf"
                   . "(list % 1) (set 1) (list :clj 1) (list :cljs (vec 2)) (map :b 1) (map :d 1) (vec 1) \"x\" ##Inf")
                  ("[\\( \\newline \\a\\b \\u03A9 \\\\ \\\"]" . "(vec \\( \\newline \\a \\b \\u03A9 \\\\ \\\")")
                  ("\"a\\\"b(\" #\"re\\\"x)\" ; c (\n d" . "\"a\\\"b(\" #\"re\\\"x)\" d")
                  ("#!/usr/bin/env bb\n(a) -1 +2 - -a 1/2 :k ::k/l" . "(list a) -1 +2 - -a 1/2 :k ::k/l")
                  ("(a [b c) d" . "(list a (vec! b c)) d")
                  ("(a b]} c)" . "(list a b c)")
                  ("x) (y" . "x (list! y)")
                  ("(a (b\n(c d)" . "(list! a (list! b)) (list c d)")
                  ("(a (b\n (c d)" . "(list! a (list! b (list c d)))")
                  ("(comment\n(a)\n)\n(b" . "(list comment (list a)) (list! b)")
                  ("(a \"unterminated\n(b)" . "(list! a \"unterminated\n(b))")
                  ("(a ' ) ^ #_" . "(list a)")
                  ;; what goes on after the end of a line
                  ("(a \"b\nc\\\"\nd\" e) \"f\\\n\" g" . "(list a \"b\nc\\\"\nd\" e) \"f\\\n\" g")
                  ("[\\\n a \\" . "(vec! \\\n a \\)")
                  ("#\"x\ny\" z" . "#\"x\ny\" z")))
    (should (equal (cons (car case) (deft-hints-dump-tree (car case)))
                   (list (car case) (cdr case))))))

;;; The mode

(defmacro deft-hints-test-with-file (rel &rest body)
  "Run BODY in a buffer with fixture REL as its file and `deft-hints-mode' on."
  (declare (indent 1))
  `(let ((file (expand-file-name ,rel deft-hints-test-project)))
     (with-temp-buffer
       (let ((coding-system-for-read 'utf-8-unix))
         (insert-file-contents file))
       (setq buffer-file-name file)
       (set-buffer-modified-p nil)
       (unwind-protect
           (progn
             (set-auto-mode)
             (deft-hints-mode 1)
             ,@body)
         (set-buffer-modified-p nil)
         (setq buffer-file-name nil)))))

(defun deft-hints-test-overlays (property)
  "The overlays of the buffer with PROPERTY, in buffer order."
  (sort (seq-filter (lambda (overlay) (overlay-get overlay property))
                    (overlays-in (point-min) (point-max)))
        (lambda (a b) (< (overlay-start a) (overlay-start b)))))

(defun deft-hints-test-line-col (pos)
  "The 1-based line and 0-based column of POS."
  (save-excursion
    (goto-char pos)
    (cons (line-number-at-pos) (- pos (line-beginning-position)))))

(defun deft-hints-test-drawn ()
  "What the overlays of the buffer show, as the lines of a dump file.
The kind of a hint is told from its face."
  (let (out)
    (dolist (overlay (deft-hints-test-overlays 'deft-hints-field))
      (should (eq (overlay-get overlay 'face) 'deft-hints-field))
      (pcase-let ((`(,line . ,col) (deft-hints-test-line-col (overlay-start overlay))))
        (push (format "field %d:%d-%d" line col (+ col (- (overlay-end overlay) (overlay-start overlay))))
              out)))
    (dolist (overlay (deft-hints-test-overlays 'deft-hints-hint))
      (let ((line (car (deft-hints-test-line-col (overlay-start overlay))))
            (string (overlay-get overlay 'after-string)))
        ;; the lines are under the line of the overlay, whole
        (should (= (overlay-start overlay) (save-excursion (goto-char (overlay-start overlay))
                                                           (line-end-position))))
        (if (< (overlay-start overlay) (point-max))
            (progn (should (= (overlay-end overlay) (1+ (overlay-start overlay))))
                   (should (string-suffix-p "\n" string))
                   (setq string (substring string 0 -1)))
          (should (string-prefix-p " \n" string))
          (should (get-text-property 0 'cursor string))
          (setq string (substring string 2)))
        (dolist (text (split-string string "\n"))
          (let* ((col (string-match "[^ ]" text))
                 (face (get-text-property col 'face text)))
            (should-not (get-text-property 0 'face (concat text " ")))
            (push (format "%s %d %d %s"
                          (pcase face
                            ('deft-hints-fields-hint "fields")
                            ('deft-hints-missing-method "missing")
                            ('deft-hints-constructor-hint "ctor"))
                          line col (substring-no-properties text col))
                  out)))))
    (nreverse out)))

(defun deft-hints-test-with (static &rest hints)
  "The dump lines STATIC with the lines HINTS added, as a dump orders them."
  (let ((fields (seq-filter (lambda (line) (string-prefix-p "field " line)) static))
        (line-of (lambda (line) (string-to-number (nth 1 (split-string line " "))))))
    (append fields
            (sort (append (seq-difference static fields) hints)
                  (lambda (a b) (< (funcall line-of a) (funcall line-of b)))))))

(defun deft-hints-test-goto (needle)
  "Put point right after the first NEEDLE and update the display."
  (goto-char (point-min))
  (search-forward needle)
  (deft-hints--update))

(ert-deftest deft-hints-test-buffers-are-drawn ()
  "In a buffer, the overlays show what the expected file says."
  (dolist (rel deft-hints-test-sources)
    (deft-hints-test-with-file rel
      (should (equal (cons rel (deft-hints-test-drawn))
                     (cons rel (deft-hints-test-expected rel))))
      ;; nothing was changed
      (should-not (buffer-modified-p))
      (should (equal (buffer-string) (deft-hints-dump-read file)))
      (should (memq buffer-undo-list '(nil t)))
      (deft-hints-mode -1)
      (should-not (deft-hints-test-drawn)))))

(ert-deftest deft-hints-test-constructor-hint-follows-point ()
  (deft-hints-test-with-file "src/shapes/core.clj"
    (let ((static (deft-hints-test-drawn))
          (args ":radius ::geo/pos :colour (optional) :border (optional)"))
      (deft-hints-test-goto "(def unit (>Circle :radius 1.0 ")
      (should (equal (deft-hints-test-drawn) (deft-hints-test-with static (concat "ctor 122 11 " args))))
      (deft-hints-test-goto "(>Point :x")
      (should (equal (deft-hints-test-drawn) (deft-hints-test-with static "ctor 122 42 :x :y")))
      (deft-hints-test-goto "(def unit ")
      (should (equal (deft-hints-test-drawn) static))
      (deft-hints-test-goto "(scale [this factor] (>Square :side")
      (should (equal (deft-hints-test-drawn) (deft-hints-test-with static "ctor 36 24 :side")))
      ;; no hint while the region is active
      (deft-hints-test-goto "(def unit (>Circle :radius 1.0 ")
      (let ((transient-mark-mode t))
        (set-mark (- (point) 3))
        (activate-mark)
        (deft-hints--update)
        (should (equal (deft-hints-test-drawn) static))
        (deactivate-mark)
        (deft-hints--update)
        (should (member (concat "ctor 122 11 " args) (deft-hints-test-drawn)))))))

(ert-deftest deft-hints-test-options ()
  "Each feature can be turned off by its option."
  (deft-hints-test-with-file "src/shapes/core.clj"
    (deft-hints-test-goto "(def unit (>Circle :radius 1.0 ")
    (cl-flet ((kinds ()
                (deft-hints--update t)
                (sort (seq-uniq (mapcar (lambda (line) (car (split-string line " "))) (deft-hints-test-drawn)))
                      #'string<)))
      (should (equal (kinds) '("ctor" "field" "fields" "missing")))
      (let ((deft-highlight-fields nil))
        (should (equal (kinds) '("ctor" "fields" "missing"))))
      (let ((deft-show-fields nil))
        (should (equal (kinds) '("ctor" "field" "missing"))))
      (let ((deft-show-constructor-args nil))
        (should (equal (kinds) '("field" "fields" "missing"))))
      (let ((deft-show-missing-methods nil))
        (should (equal (kinds) '("ctor" "field" "fields"))))
      (should (equal (kinds) '("ctor" "field" "fields" "missing"))))))

(ert-deftest deft-hints-test-setting-an-option-redraws ()
  "Customizing an option redraws the buffers that are shown."
  (deft-hints-test-with-file "src/shapes/geo.clj"
    (save-window-excursion
      (set-window-buffer (selected-window) (current-buffer))
      (unwind-protect
          (progn
            (customize-set-variable 'deft-highlight-fields nil)
            (should (equal (deft-hints-test-drawn) '("fields 17 2 [x y]")))
            (customize-set-variable 'deft-show-fields nil)
            (should-not (deft-hints-test-drawn)))
        (customize-set-variable 'deft-highlight-fields t)
        (customize-set-variable 'deft-show-fields t))
      (should (equal (deft-hints-test-drawn) (deft-hints-test-expected "src/shapes/geo.clj"))))))

(ert-deftest deft-hints-test-typing ()
  "Hints appear as the text is typed, and only the typed text is in the buffer."
  (deft-hints-test-with-file "src/shapes/draw.cljc"
    (erase-buffer)
    (cl-flet ((type (text)
                (goto-char (point-max))
                (insert text)
                (deft-hints--update)
                (deft-hints-test-drawn)))
      (should-not (type "(ns shapes.scratch\n  (:require [shapes.core :as core]))\n\n"))
      (should-not (type "(defnt area [c] core/Circ"))
      (should (equal (type "le") '("fields 4 2 [radius :shapes.geo/pos colour border]")))
      (should (equal (type "\n  (* radius 2")
                     '("field 5:5-11" "fields 4 2 [radius :shapes.geo/pos colour border]")))
      (should (equal (last (type ")\n\n(core/>Circle "))
                     '("ctor 7 1 :radius :shapes.geo/pos :colour (optional) :border (optional)")))
      (should (equal (last (type ":radius 1)\n(deft Dot []\n  core/Shape") 3)
                     '("missing 9 2 (area [this] ..)" "missing 9 2 (perimeter [this] ..)"
                       "missing 9 2 (scale [this factor] ..)")))
      (should (equal (last (type "\n  (area [this] 0)\n  (scale [this factor] this)") 1)
                     '("missing 11 2 (perimeter [this] ..)")))
      (should (equal (buffer-string)
                     (concat "(ns shapes.scratch\n  (:require [shapes.core :as core]))\n\n"
                             "(defnt area [c] core/Circle\n  (* radius 2)\n\n(core/>Circle :radius 1)\n"
                             "(deft Dot []\n  core/Shape\n  (area [this] 0)\n  (scale [this factor] this)"))))))

(ert-deftest deft-hints-test-narrowing ()
  "A narrowed buffer is analysed whole and drawn in the right place."
  (deft-hints-test-with-file "src/shapes/core.clj"
    (goto-char (point-min))
    (search-forward "(defnt circle-area")
    (narrow-to-defun)
    (deft-hints--update t)
    (should (equal (deft-hints-test-drawn)
                   '("field 2:13-19" "field 2:20-26" "fields 1 2 [radius ::geo/pos colour border]")))
    (widen)
    (should (equal (deft-hints-test-drawn) (deft-hints-test-expected "src/shapes/core.clj")))))

(ert-deftest deft-hints-test-updates-when-idle ()
  "An edit or a command schedules an update, which an idle timer runs."
  (deft-hints-test-with-file "src/shapes/geo.clj"
    (should (memq #'deft-hints--schedule post-command-hook))
    (should (memq #'deft-hints--schedule after-change-functions))
    (goto-char (point-max))
    (insert "(defnt f [p] Point\n  x)")
    (should (timerp deft-hints--timer))
    (should (equal (deft-hints-test-drawn) (deft-hints-test-expected "src/shapes/geo.clj")))
    (ert-run-idle-timers)
    (should (equal (last (deft-hints-test-drawn) 2) '("fields 17 2 [x y]" "fields 19 2 [x y]")))
    (should (member "field 20:2-3" (deft-hints-test-drawn)))
    ;; a move alone
    (goto-char (point-min))
    (search-forward "(defnt norm")
    (insert " (>Point ")
    (ert-run-idle-timers)
    (should (member "ctor 17 13 :x :y" (deft-hints-test-drawn)))
    ;; the timer runs when another buffer is current
    (goto-char (point-min))
    (run-hooks 'post-command-hook)
    (with-temp-buffer
      (ert-run-idle-timers))
    (should-not (member "ctor 17 13 :x :y" (deft-hints-test-drawn)))
    (deft-hints-mode -1)
    (should-not deft-hints--timer)
    (should-not (memq #'deft-hints--schedule post-command-hook))))

(ert-deftest deft-hints-test-other-files ()
  "A change in another file shows after `deft-hints-refresh' or a save."
  (let* ((scratch (make-temp-file "deft-hints" t))
         (deft-hints-test-project (file-name-as-directory (expand-file-name "project" scratch))))
    (unwind-protect
        (progn
          (copy-directory (expand-file-name "project" deft-hints-test-fixtures)
                          (expand-file-name "project" scratch))
          (deft-hints-test-with-file "src/shapes/app.cljs"
            (should (member "fields 12 2 [radius :shapes.geo/pos colour border]" (deft-hints-test-drawn)))
            (let ((core (expand-file-name "src/shapes/core.clj" deft-hints-test-project)))
              (with-temp-file core
                (insert-file-contents core)
                (search-forward ":optional border]")
                (replace-match ":optional border weight]")))
            (deft-hints-refresh)
            (deft-hints--update)
            (should (member "fields 12 2 [radius :shapes.geo/pos colour border weight]"
                            (deft-hints-test-drawn)))
            ;; a namespace that did not exist when it was first looked for
            (goto-char (point-max))
            (insert "(defnt f [x] added/Thing\n  size)")
            (re-search-backward "shapes.geo :as geo")
            (replace-match "shapes.added :as added")
            (deft-hints--update)
            (should-not (member "fields 16 2 [size]" (deft-hints-test-drawn)))
            (with-temp-file (expand-file-name "src/shapes/added.cljc" deft-hints-test-project)
              (insert "(ns shapes.added)\n(deft Thing [size])\n"))
            (deft-hints--update)
            (should-not (member "fields 16 2 [size]" (deft-hints-test-drawn)))
            (let ((inhibit-message t))
              (save-buffer))
            (deft-hints--update)
            (should (member "fields 16 2 [size]" (deft-hints-test-drawn)))))
      (delete-directory scratch t))))

(ert-deftest deft-hints-test-last-line-and-errors ()
  "A hint under a last line without newline, and text the reader cannot nest."
  (with-temp-buffer
    (insert "(deft A [b])\n(defnt f [x] A")
    (deft-hints-mode 1)
    (should (equal (deft-hints-test-drawn) '("fields 2 2 [b]")))
    ;; under a line that has another hint, the constructor comes last
    (insert " (>A ")
    (deft-hints--update)
    (should (equal (deft-hints-test-drawn) '("fields 2 2 [b]" "ctor 2 16 :b")))
    (erase-buffer)
    ;; deep, but not too deep
    (insert "(deft A [b])\n(defnt f [x] A " (apply #'concat (make-list 390 "(do ")) "b" (make-string 391 ?\)))
    (deft-hints--update)
    (should (equal (deft-hints-test-drawn) '("field 2:1575-1576" "fields 2 2 [b]")))
    ;; too deep for the reader: nothing is drawn, the error is reported
    ;; once, and the text is not read again until it changes
    (goto-char (point-max))
    (insert (make-string 20000 ?\())
    (let ((messages 0) (analyses 0))
      (cl-letf (((symbol-function 'message) (lambda (&rest _) (cl-incf messages)))
                ((symbol-function 'deft-hints--analyze)
                 (let ((analyze (symbol-function 'deft-hints--analyze)))
                   (lambda (&rest args) (cl-incf analyses) (apply analyze args)))))
        (deft-hints--update)
        (should-not (deft-hints-test-drawn))
        (deft-hints--update)
        (insert "(")
        (deft-hints--update))
      (should (equal (list messages analyses) '(1 2))))
    (should-not (deft-hints-test-drawn))
    (erase-buffer)
    (insert "(deft A [b])\n(defnt f [x] A\n  b)\n")
    (deft-hints--update)
    (should (equal (deft-hints-test-drawn) '("field 3:2-3" "fields 2 2 [b]")))))
;;; deft-hints-tests.el ends here
