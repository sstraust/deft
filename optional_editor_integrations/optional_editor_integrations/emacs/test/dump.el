;;; dump.el --- print the analysis of fixture files -*- lexical-binding: t; -*-
;;
;;   emacs -Q --batch -l deft-hints.el -l test/dump.el -f deft-hints-dump-cases ROOT CASES
;;
;; CASES has lines "PATH<TAB>LENGTH<TAB>CURSOR": analyse the first LENGTH
;; characters of ROOT/PATH ("-" for all of it) with the cursor at
;; character offset CURSOR ("-" for none), and print
;;
;;   field LINE:COL-COL       a highlighted field (line 1-based, columns
;;                            0-based, in characters)
;;   fields LINE COL TEXT     a hint below LINE, indented by COL
;;   missing LINE COL TEXT
;;   ctor LINE COL TEXT       only with a cursor
;;
;; With CURSOR "tree" it prints what the reader made of the text instead.
;; The Vim and VS Code tests have the same command; the outputs must be
;; equal.

(require 'deft-hints)

(defun deft-hints-dump (text file cursor)
  "The dump lines of TEXT, the contents of FILE, with the cursor at offset CURSOR."
  (let* ((info (deft-hints--analyze text file))
         (annotations (deft-hints--annotate info))
         (ctor (and cursor (deft-hints--ctor-hint info cursor)))
         (hints (sort (append (cdr annotations) (and ctor (list ctor)))
                      (lambda (a b) (< (nth 1 a) (nth 1 b))))))
    (append
     (mapcar (pcase-lambda (`(,start . ,end))
               (let ((col (deft-hints--col info start)))
                 (format "field %d:%d-%d" (1+ (deft-hints--line info start)) col (+ col (- end start)))))
             (sort (car annotations) (lambda (a b) (< (car a) (car b)))))
     (mapcar (pcase-lambda (`(,kind ,line ,col ,text))
               (format "%s %d %d %s" kind (1+ line) col text))
             hints))))

(defun deft-hints-dump-tree (text)
  "A compact picture of what the reader made of TEXT."
  (cl-labels ((show (node)
                (if (memq (deft-hints--n-type node) '(list vec map set))
                    (format "(%s%s%s)" (deft-hints--n-type node)
                            (if (deft-hints--n-closed node) "" "!")
                            (mapconcat (lambda (kid) (concat " " (show kid)))
                                       (deft-hints--n-kids node) ""))
                  (concat (and (deft-hints--n-quoted node) "'")
                          (substring text (deft-hints--n-start node) (deft-hints--n-end node))))))
    (list (mapconcat #'show (deft-hints--parse text) " "))))

(defun deft-hints-dump-read (file)
  "The contents of FILE as a string."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-unix))
      (insert-file-contents file))
    (buffer-string)))

(defun deft-hints-dump-cases ()
  "Print the dump of each case in the file named by the command line."
  (pcase-let ((`(,root ,cases) command-line-args-left)
              (coding-system-for-write 'utf-8-unix))
    (setq command-line-args-left nil)
    (dolist (line (split-string (deft-hints-dump-read cases) "\n" t))
      (pcase-let* ((`(,rel ,length ,cursor) (split-string line "\t"))
                   (file (expand-file-name rel root))
                   (text (deft-hints-dump-read file))
                   (text (if (equal length "-") text (substring text 0 (min (length text) (string-to-number length))))))
        (princ (format "## %s %s %s\n" rel length cursor))
        (dolist (out (cond ((equal cursor "tree") (deft-hints-dump-tree text))
                           (t (deft-hints-dump text file (and (not (equal cursor "-")) (string-to-number cursor))))))
          (princ out)
          (princ "\n"))))))
;;; dump.el ends here
