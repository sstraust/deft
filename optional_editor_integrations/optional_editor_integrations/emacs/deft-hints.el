;;; deft-hints.el --- Field highlighting and hints for the deft Clojure library -*- lexical-binding: t; -*-

;; Keywords: languages, clojure
;; Package-Requires: ((emacs "28.1"))
;; URL: https://github.com/sstraust/deft

;;; Commentary:

;; Editor support for deft (https://github.com/sstraust/deft), which
;; defines types as maps with `deft', protocols with `defp', and binds
;; the fields of a type in the body of a `defnt' or `witht'.
;;
;; `deft-hints-mode' is a minor mode for Clojure buffers that shows what
;; those macros do behind the scenes.  Each part has its own option:
;;
;; `deft-highlight-fields'
;;     Uses of a field get `deft-hints-field' (dark orange) wherever deft
;;     binds it: in the body of a `defnt', of a `witht', and of a method
;;     in a `deft'.  A use that a local shadows is left alone.
;;
;;       (defnt area [c] Circle
;;         (* Math/PI radius radius))      ; both radius are highlighted
;;
;; `deft-show-fields'
;;     Under the first line of a `defnt', a line lists the fields of its
;;     type:
;;
;;       (defnt area [c] Circle
;;         [radius position]               ; shown, not in the buffer
;;
;; `deft-show-constructor-args'
;;     While point is inside a constructor call, a line under it lists
;;     the arguments:
;;
;;       (>Circle :radius 1.0
;;        :radius :position :colour (optional)
;;
;; `deft-show-missing-methods'
;;     In a `deft', under each protocol, one line for every method of
;;     the protocol that is not implemented yet:
;;
;;       (deft Circle [radius]
;;         Shape
;;         (area [this] ..)
;;         (perimeter [this] ..)
;;
;; The lines are overlays: the buffer text is never changed.
;;
;; The four options have the names of the settings of the Vim and VS Code
;; integrations (g:deft_show_fields, deft.showFields); everything else
;; here is deft-hints-, as `deft' is the prefix of a note-taking package.
;;
;; Everything comes from reading the source, so it works without a REPL
;; and on forms that are still being typed.  A type or protocol from
;; another namespace is found through the `ns' form (:as, :refer,
;; :refer :all) and read from the file on disk, which is looked for
;; under the source directories of the project.  What is only in a
;; dependency's jar, or made by a macro, is not found, and nothing is
;; shown for it.
;;
;; Setup:
;;
;;   (require 'deft-hints)
;;   (add-hook 'clojure-mode-hook #'deft-hints-mode)
;;
;; (clojurescript-mode and clojurec-mode derive from clojure-mode; for
;; the tree-sitter modes add the hook to `clojure-ts-mode-hook' too.)

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;;; Options

(defgroup deft-hints nil
  "Field highlighting and hints for the deft Clojure library."
  :group 'languages
  :prefix "deft-hints-")

(defvar deft-hints-mode)

(defun deft-hints--set (symbol value)
  "Set option SYMBOL to VALUE and redraw."
  (set-default symbol value)
  (deft-hints-refresh))

(defcustom deft-highlight-fields t
  "Non-nil highlights the fields of a type where deft binds them."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'deft-hints--set)

(defcustom deft-show-fields t
  "Non-nil shows the fields of the type under the first line of a `defnt'."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'deft-hints--set)

(defcustom deft-show-constructor-args t
  "Non-nil shows a constructor's arguments while point is in a (>Type ...) call."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'deft-hints--set)

(defcustom deft-show-missing-methods t
  "Non-nil shows, in a `deft', the protocol methods not implemented yet."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'deft-hints--set)

(defcustom deft-hints-idle-delay 0.1
  "Seconds of idle time before the display follows an edit or a move."
  :type 'number)

(defface deft-hints-field
  '((((background light)) :foreground "DarkOrange3")
    (t :foreground "dark orange"))
  "Face for a use of a field that deft binds.")

(defface deft-hints-fields-hint
  '((t :inherit deft-hints-field :slant italic))
  "Face for the list of fields shown under a `defnt'.")

(defface deft-hints-constructor-hint
  '((t :inherit shadow :slant italic))
  "Face for the arguments shown under a constructor call.")

(defface deft-hints-missing-method
  '((((background light)) :foreground "dark orchid" :slant italic)
    (t :foreground "orchid" :slant italic))
  "Face for a protocol method that a `deft' does not implement yet.")

;;; Reader
;;
;; The analysis works on the text of a file as a string; all positions
;; are 0-based offsets into it.  The Vim and VS Code integrations follow
;; the same rules, and the files under test/fixtures hold all three to
;; the same output.

(cl-defstruct (deft-hints--node (:conc-name deft-hints--n-)
                                (:constructor deft-hints--node))
  "A form.  TYPE is list, vec, map, set, sym, kw, str or other.
An atom has TEXT (symbols and keywords only).  A collection has KIDS
and CLOSED; one that is not closed has END at the end of its last
token and STOP where the reader gave up on it.  QUOTED marks a quoted
form."
  type start end text kids closed stop quoted)

(defconst deft-hints--symbol-chars "[^] \t\n\r\f,()[{}\";@^`~\\]*"
  "Matches the rest of a symbol, keyword or number.")

(defun deft-hints--tokenize (text)
  "Split TEXT into a vector of tokens (KIND START END ...).
KIND is one of
  open     followed by the node type, the closing character and
           whether it starts a line
  close    followed by the closing character
  sym kw str other   atoms
  discard  #_: the next form is not code
  meta     ^: the next form is metadata of the one after it
  quote    \\=' \\=` #\\=': the next form is quoted"
  (let ((n (length text))
        (i 0)
        (toks nil)
        (case-fold-search nil))
    (cl-flet* ((sym-end (j)
                 (string-match deft-hints--symbol-chars text (min j n))
                 (match-end 0))
               (str-end (j)
                 (let (end)
                   (while (and (not end) (< j n))
                     (let ((k (string-match "[\"\\]" text j)))
                       (cond ((null k) (setq j n))
                             ((eq (aref text k) ?\\) (setq j (+ k 2)))
                             (t (setq end (1+ k))))))
                   (or end n)))
               (line-end (j) (or (string-search "\n" text j) n))
               (tok (kind start end &rest more)
                 (push (apply #'list kind start end more) toks)
                 (setq i end))
               (open (start end type closer)
                 (push (list 'open start end type closer
                             (or (= start 0) (eq (aref text (1- start)) ?\n)))
                       toks)
                 (setq i end)))
      (while (< i n)
        (let ((c (aref text i))
              (d (and (< (1+ i) n) (aref text (1+ i)))))
          (cond
           ((memq c '(?\s ?\t ?\n ?\r ?\f ?,)) (setq i (1+ i)))
           ((eq c ?\;) (setq i (line-end i)))
           ((eq c ?\() (open i (1+ i) 'list ?\)))
           ((eq c ?\[) (open i (1+ i) 'vec ?\]))
           ((eq c ?{) (open i (1+ i) 'map ?}))
           ((memq c '(?\) ?\] ?})) (tok 'close i (1+ i) c))
           ((eq c ?\") (tok 'str i (str-end (1+ i))))
           ((eq c ?\\)
            ;; \a  \newline  Ω  \(
            (let ((j (min n (+ i 2))))
              (when (and d (string-match-p "[A-Za-z0-9]" (string d)))
                (string-match "[A-Za-z0-9]*" text j)
                (setq j (match-end 0)))
              (tok 'other i j)))
           ((eq c ?^) (tok 'meta i (1+ i)))
           ((memq c '(?' ?`)) (tok 'quote i (1+ i)))
           ((eq c ?~) (setq i (+ i (if (eq d ?@) 2 1))))
           ((eq c ?@) (setq i (1+ i)))
           ((eq c ?#)
            (cond
             ((eq d ?\() (open i (+ i 2) 'list ?\)))
             ((eq d ?{) (open i (+ i 2) 'set ?}))
             ((eq d ?\") (tok 'str i (str-end (+ i 2))))
             ((eq d ?_) (tok 'discard i (+ i 2)))
             ((eq d ?^) (tok 'meta i (+ i 2)))
             ((eq d ?') (tok 'quote i (+ i 2)))
             ((eq d ?!) (setq i (line-end i)))
             ((eq d ??)
              ;; reader conditional: #?(...) and #?@(...)
              (let ((j (+ i 2)))
                (when (and (< j n) (eq (aref text j) ?@)) (setq j (1+ j)))
                (if (and (< j n) (eq (aref text j) ?\())
                    (open i (1+ j) 'list ?\))
                  (setq i j))))
             ((eq d ?#) (tok 'other i (sym-end (+ i 2))))
             ;; #:ns{...}, #inst "...", #js {...}: the tag is skipped,
             ;; the form stays
             (t (setq i (sym-end (1+ i))))))
           (t
            (tok (cond ((eq c ?:) 'kw)
                       ((or (<= ?0 c ?9) (and (memq c '(?+ ?-)) d (<= ?0 d ?9))) 'other)
                       (t 'sym))
                 i (sym-end i)))))))
    (vconcat (nreverse toks))))

(defun deft-hints--parse (text)
  "Read TEXT into a list of top-level nodes.
The reader never fails.  A closer closes the nearest collection of its
kind and ends the unclosed ones inside it; one that matches nothing is
skipped.  When a top-level form is still open at the end of the text,
it is cut at the next \"(\" in column 0: the text is being typed, and a
form that starts a line there is almost certainly the next top-level
form, not part of this one."
  (let* ((toks (deft-hints--tokenize text))
         (n (length toks))
         (expect (list (cons ?\) 0) (cons ?\] 0) (cons ?} 0)))
         (root nil)
         (i 0))
    (cl-labels
        ((stop-at (j) (if (< j n) (nth 1 (aref toks j)) (length text)))
         ;; Read the form at token I, not going past token LIMIT.
         ;; Returns (NODE-OR-NIL NEXT-TOKEN RAN-INTO-LIMIT).
         (form (i limit)
           (let* ((tok (and (< i limit) (aref toks i)))
                  (kind (car tok)))
             (cond
              ((or (null tok) (eq kind 'close)) (list nil i nil))
              ((memq kind '(discard meta quote))
               (let ((r (form (1+ i) limit)))
                 (cond ((eq kind 'quote)
                        (when (car r) (setf (deft-hints--n-quoted (car r)) t)))
                       ((and (eq kind 'meta) (not (nth 2 r)))
                        (setq r (form (max (nth 1 r) (1+ i)) limit)))
                       (t (setcar r nil)))
                 (list (car r) (max (nth 1 r) (1+ i)) (nth 2 r))))
              ((not (eq kind 'open))
               (list (deft-hints--node
                      :type kind :start (nth 1 tok) :end (nth 2 tok)
                      :text (and (memq kind '(sym kw))
                                 (substring text (nth 1 tok) (nth 2 tok))))
                     (1+ i) nil))
              (t
               (let ((node (deft-hints--node :type (nth 3 tok)
                                             :start (nth 1 tok) :end (nth 2 tok)))
                     (closer (nth 4 tok))
                     (j (1+ i))
                     kids hit done)
                 (cl-incf (alist-get closer expect))
                 (while (not done)
                   (let ((u (and (< j limit) (aref toks j))))
                     (cond
                      ((null u)
                       (setf (deft-hints--n-stop node) (stop-at limit))
                       (setq hit t done t))
                      ((not (eq (car u) 'close))
                       (let ((r (form j limit)))
                         (when (car r) (push (car r) kids))
                         (setq j (nth 1 r))
                         (setf (deft-hints--n-end node) (nth 2 (aref toks (1- j))))
                         (when (nth 2 r)
                           (setf (deft-hints--n-stop node) (stop-at limit))
                           (setq hit t done t))))
                      ((eq (nth 3 u) closer)
                       (setf (deft-hints--n-end node) (nth 2 u)
                             (deft-hints--n-closed node) t)
                       (setq j (1+ j) done t))
                      ((> (alist-get (nth 3 u) expect) 0)
                       (setf (deft-hints--n-stop node) (nth 1 u))
                       (setq done t))
                      (t (setq j (1+ j))))))
                 (cl-decf (alist-get closer expect))
                 (setf (deft-hints--n-kids node) (nreverse kids))
                 (list node j hit)))))))
      (while (< i n)
        (if (eq (car (aref toks i)) 'close)
            (setq i (1+ i))
          (let ((r (form i n)))
            (when (nth 2 r)
              (let ((j (1+ i)))
                (while (and (< j n)
                            (let ((tok (aref toks j)))
                              (not (and (eq (car tok) 'open) (eq (nth 4 tok) ?\)) (nth 5 tok)))))
                  (setq j (1+ j)))
                (when (< j n) (setq r (form i j)))))
            (when (car r) (push (car r) root))
            (setq i (nth 1 r))))))
    (nreverse root)))

;;; Definitions

(cl-defstruct (deft-hints--info (:conc-name deft-hints--i-)
                                (:constructor deft-hints--info))
  "What is known about one file: FILE, its TEXT and ROOT nodes, the
offsets where its lines start, its NS, the ALIASES and REFERS of the ns
form as lists of (NAME . NAMESPACE), the namespaces it refers all of,
and the TYPES and PROTOS it defines."
  file text root line-starts ns aliases refers refer-all types protos)

(defun deft-hints--sym-p (node)
  "Non-nil when NODE is a symbol."
  (and node (eq (deft-hints--n-type node) 'sym)))

(defun deft-hints--kw-p (node &optional text)
  "Non-nil when NODE is a keyword, the keyword TEXT if given."
  (and node (eq (deft-hints--n-type node) 'kw)
       (or (null text) (equal (deft-hints--n-text node) text))))

(defun deft-hints--is (node type)
  "Non-nil when NODE has TYPE."
  (and node (eq (deft-hints--n-type node) type)))

(defun deft-hints--split (text)
  "Split symbol TEXT into (NAMESPACE . NAME); NAMESPACE is nil without one."
  (let ((i (string-search "/" text)))
    (if (and i (> i 0) (> (length text) 1))
        (cons (substring text 0 i) (substring text (1+ i)))
      (cons nil text))))

(defun deft-hints--head (node)
  "The name NODE is called by, without its namespace: (d/deft ...) is \"deft\"."
  (and (deft-hints--is node 'list)
       (deft-hints--sym-p (car (deft-hints--n-kids node)))
       (cdr (deft-hints--split (deft-hints--n-text (car (deft-hints--n-kids node)))))))

(defun deft-hints--parse-fields (vec)
  "The fields of (deft Name VEC), as deft's compute-fields-to-types reads them.
That is any number of :optional, a name, then maybe \"- schema\".  A
name is a symbol, or a namespaced keyword that is not destructured.
Returns a list of (NAME KEYWORDP OPTIONALP)."
  (let ((kids (deft-hints--n-kids vec))
        fields)
    (while kids
      (let (optional)
        (while (deft-hints--kw-p (car kids) ":optional")
          (setq optional t kids (cdr kids)))
        (when kids
          (let ((field (car kids))
                (next (cadr kids)))
            (setq kids (nthcdr (if (and (deft-hints--sym-p next)
                                        (equal (deft-hints--n-text next) "-"))
                                   3 1)
                               kids))
            (when (memq (deft-hints--n-type field) '(sym kw))
              (push (list (deft-hints--n-text field) (deft-hints--kw-p field) optional)
                    fields))))))
    (nreverse fields)))

(defun deft-hints--parse-deft (node)
  "Parse the deft form NODE:
  (deft Name [fields] :record-like? opts...
    Protocol opts... (method [args] body)...)
Returns (:name NAME :start START :fields FIELDS :blocks BLOCKS) where a
block is (:proto NODE :opts ((KEYWORD . NODE)...) :impls NODES :last NODE)
with the last option first, or nil when the form has no name and field
vector yet."
  (let ((kids (deft-hints--n-kids node)))
    (when (and (deft-hints--sym-p (nth 1 kids)) (deft-hints--is (nth 2 kids) 'vec))
      (let ((rest (nthcdr 3 kids))
            blocks)
        (while (deft-hints--kw-p (car rest) ":record-like") (setq rest (cdr rest)))
        (while (deft-hints--kw-p (car rest)) (setq rest (cddr rest)))
        (while rest
          (let ((proto (car rest)) (last (car rest)) opts impls)
            (setq rest (cdr rest))
            (while (deft-hints--kw-p (car rest))
              (push (cons (deft-hints--n-text (car rest)) (cadr rest)) opts)
              (setq last (or (cadr rest) (car rest))
                    rest (cddr rest)))
            (while (deft-hints--is (car rest) 'list)
              (push (car rest) impls)
              (setq last (car rest)
                    rest (cdr rest)))
            (push (list :proto proto :opts opts :impls (nreverse impls) :last last) blocks)))
        (list :name (deft-hints--n-text (nth 1 kids))
              :start (deft-hints--n-start node)
              :fields (deft-hints--parse-fields (nth 2 kids))
              :blocks (nreverse blocks))))))

(defun deft-hints--parse-defp (node text)
  "Parse the defp form NODE of TEXT:
  (defp Name docstring? opts... (method [args]...)...)
Returns (:name NAME :start START :methods ((NAME . ARGS)...)
:externals SYMBOLS :extends SYMBOLS), or nil without a name."
  (let* ((kids (deft-hints--n-kids node))
         (rest (nthcdr 2 kids))
         opts methods externals)
    (when (deft-hints--sym-p (nth 1 kids))
      (while (cond ((deft-hints--is (car rest) 'str) (setq rest (cdr rest)) t)
                   ((deft-hints--kw-p (car rest))
                    (push (cons (deft-hints--n-text (car rest)) (cadr rest)) opts)
                    (setq rest (cddr rest))
                    t)))
      (dolist (sig rest)
        (when (and (deft-hints--is sig 'list) (deft-hints--sym-p (car (deft-hints--n-kids sig))))
          (let ((args (seq-find (lambda (kid) (deft-hints--is kid 'vec)) (deft-hints--n-kids sig))))
            (push (cons (deft-hints--n-text (car (deft-hints--n-kids sig)))
                        (if args
                            (replace-regexp-in-string
                             "[ \t\r\n\f]+" " "
                             (substring text (deft-hints--n-start args) (deft-hints--n-end args)))
                          "[this]"))
                  methods))))
      (cl-flet ((items (key)
                  (let ((vec (cdr (assoc key opts))))
                    (and (deft-hints--is vec 'vec) (deft-hints--n-kids vec)))))
        (dolist (m (items ":external-methods"))
          (cond ((deft-hints--sym-p m) (push (deft-hints--n-text m) externals))
                ((deft-hints--is m 'map)
                 ;; {:method draw :key-fn f}
                 (let ((value (cadr (seq-drop-while (lambda (kid) (not (deft-hints--kw-p kid ":method")))
                                                    (deft-hints--n-kids m)))))
                   (when (deft-hints--sym-p value) (push (deft-hints--n-text value) externals))))))
        (list :name (deft-hints--n-text (nth 1 kids))
              :start (deft-hints--n-start node)
              :methods (nreverse methods)
              :externals (nreverse externals)
              :extends (mapcar #'deft-hints--n-text
                               (seq-filter #'deft-hints--sym-p (items ":extends"))))))))

(defun deft-hints--parse-ns (info)
  "Fill in the namespace of INFO and what its ns form requires."
  (when-let* ((form (seq-find (lambda (node)
                                (and (equal (deft-hints--head node) "ns")
                                     (equal (deft-hints--n-text (car (deft-hints--n-kids node))) "ns")))
                              (deft-hints--i-root info)))
              (name (nth 1 (deft-hints--n-kids form)))
              ((deft-hints--sym-p name)))
    (setf (deft-hints--i-ns info) (deft-hints--n-text name))
    (let (aliases refers refer-all)
      (dolist (clause (deft-hints--n-kids form))
        (when-let* (((deft-hints--is clause 'list))
                    (head (car (deft-hints--n-kids clause)))
                    ((deft-hints--kw-p head))
                    (kind (deft-hints--n-text head))
                    ((member kind '(":require" ":require-macros" ":use"))))
          (dolist (spec (cdr (deft-hints--n-kids clause)))
            (cond
             ((deft-hints--sym-p spec)
              (when (equal kind ":use") (push (deft-hints--n-text spec) refer-all)))
             ((and (deft-hints--is spec 'vec) (deft-hints--sym-p (car (deft-hints--n-kids spec))))
              (let ((lib (deft-hints--n-text (car (deft-hints--n-kids spec))))
                    (opts (cdr (deft-hints--n-kids spec)))
                    (all (equal kind ":use")))
                (while (and (cdr opts) (deft-hints--kw-p (car opts)))
                  (let ((opt (deft-hints--n-text (car opts)))
                        (value (cadr opts)))
                    (cond
                     ((and (member opt '(":as" ":as-alias")) (deft-hints--sym-p value))
                      (push (cons (deft-hints--n-text value) lib) aliases))
                     ((member opt '(":refer" ":refer-macros" ":only"))
                      (setq all (deft-hints--kw-p value ":all"))
                      (when (deft-hints--is value 'vec)
                        (dolist (name (deft-hints--n-kids value))
                          (when (deft-hints--sym-p name)
                            (push (cons (deft-hints--n-text name) lib) refers)))))))
                  (setq opts (cddr opts)))
                (when all (push lib refer-all))))))))
      (setf (deft-hints--i-aliases info) (nreverse aliases)
            (deft-hints--i-refers info) (nreverse refers)
            (deft-hints--i-refer-all info) (nreverse refer-all)))))

(defun deft-hints--analyze (text file)
  "Everything the other functions need to know about TEXT, the contents of FILE."
  (let* ((root (deft-hints--parse text))
         (info (deft-hints--info :file file :text text :root root))
         (starts (list 0))
         (i -1)
         types protos)
    (while (setq i (string-search "\n" text (1+ i)))
      (push (1+ i) starts))
    (setf (deft-hints--i-line-starts info) (vconcat (nreverse starts)))
    (deft-hints--parse-ns info)
    ;; deft and defp are found at any depth: tests define them inside deftest.
    (cl-labels ((visit (node)
                  (when (deft-hints--n-kids node)
                    (pcase (deft-hints--head node)
                      ("deft" (when-let ((def (deft-hints--parse-deft node))) (push def types)))
                      ("defp" (when-let ((def (deft-hints--parse-defp node text))) (push def protos))))
                    (mapc #'visit (deft-hints--n-kids node)))))
      (mapc #'visit root))
    (setf (deft-hints--i-types info) (nreverse types)
          (deft-hints--i-protos info) (nreverse protos))
    info))

(defun deft-hints--line (info offset)
  "The 0-based line of OFFSET in the text of INFO."
  (let* ((starts (deft-hints--i-line-starts info))
         (lo 0)
         (hi (1- (length starts))))
    (while (< lo hi)
      (let ((mid (/ (+ lo hi 1) 2)))
        (if (<= (aref starts mid) offset) (setq lo mid) (setq hi (1- mid)))))
    lo))

(defun deft-hints--col (info offset)
  "The column of OFFSET in the text of INFO."
  (- offset (aref (deft-hints--i-line-starts info) (deft-hints--line info offset))))

;;; Workspace
;;
;; Other files of the project are read from disk and parsed again when
;; their modification time or size changes; where a namespace lives is
;; remembered until `deft-hints-refresh'.

(defconst deft-hints--markers
  '("deps.edn" "project.clj" "shadow-cljs.edn" "bb.edn" "build.boot" ".git")
  "Files that mark the root directory of a project.")

(defconst deft-hints--skip-dirs '("node_modules" "target" "out")
  "Directories that hold no sources.")

(defconst deft-hints--source-dir-depth 3
  "How deep under a project root a source directory may be.")

(defvar deft-hints--files (make-hash-table :test #'equal)
  "File name to (KEY . INFO), the analysis of the file as it was at KEY.")

(defvar deft-hints--ns-files (make-hash-table :test #'equal)
  "\"FILE\\nNAMESPACE\" to the file that defines NAMESPACE for FILE, or nil.")

(defvar deft-hints--dirs (make-hash-table :test #'equal)
  "Project root to the directories under it that may be source paths.")

(defvar deft-hints--generation 0
  "Goes up when files other than the buffer's may have changed.")

(defun deft-hints--load (file)
  "The analysis of FILE on disk, or nil."
  (when-let* (((file-regular-p file))
              (attributes (file-attributes file))
              (key (list (file-attribute-modification-time attributes)
                         (file-attribute-size attributes))))
    (let ((cached (gethash file deft-hints--files)))
      (if (equal (car cached) key)
          (cdr cached)
        (when-let ((text (ignore-errors
                           (with-temp-buffer
                             (let ((coding-system-for-read 'utf-8))
                               (insert-file-contents file))
                             (buffer-string)))))
          (let ((info (deft-hints--analyze text file)))
            (puthash file (cons key info) deft-hints--files)
            info))))))

(defun deft-hints--source-dirs (root)
  "The directories under ROOT, ROOT first, nearest first.
At most `deft-hints--source-dir-depth' deep: the places a source path
may be."
  (or (gethash root deft-hints--dirs)
      (let ((dirs (list root))
            (level (list root)))
        (dotimes (_ deft-hints--source-dir-depth)
          (let (next)
            (dolist (dir level)
              (dolist (name (sort (ignore-errors (directory-files dir nil nil t)) #'string<))
                (let ((sub (concat dir "/" name)))
                  (unless (or (string-prefix-p "." name)
                              (member name deft-hints--skip-dirs)
                              (not (file-directory-p sub)))
                    (push sub next)))))
            (setq level (nreverse next)
                  dirs (append dirs level))))
        (puthash root dirs deft-hints--dirs))))

(defun deft-hints--ns-path (ns)
  "The path of namespace NS under a source directory, without extension."
  (string-replace "-" "_" (string-replace "." "/" ns)))

(defun deft-hints--find-ns-file (info ns)
  "The file that defines namespace NS, looked for from the file of INFO.
First under its own source path, then in the directories of each
project it is in (a directory with one of `deft-hints--markers'), up to
the repository root."
  (let* ((file (deft-hints--i-file info))
         (exts (pcase (file-name-extension file)
                 ("cljs" '(".cljs" ".cljc" ".clj"))
                 ("cljc" '(".cljc" ".clj" ".cljs"))
                 (_ '(".clj" ".cljc" ".cljs"))))
         (rel (deft-hints--ns-path ns))
         (dir (directory-file-name (file-name-directory file)))
         (own (file-name-sans-extension file))
         (tail (and (deft-hints--i-ns info)
                    (concat "/" (deft-hints--ns-path (deft-hints--i-ns info)))))
         (find (lambda (dirs)
                 (seq-some (lambda (dir)
                             (seq-some (lambda (ext)
                                         (let ((candidate (concat dir "/" rel ext)))
                                           (and (file-regular-p candidate) candidate)))
                                       exts))
                           dirs)))
         (found (funcall find (list (if (and tail (string-suffix-p tail own))
                                        (substring own 0 (- (length tail)))
                                      dir)))))
    (while (and dir (not found))
      (when (seq-some (lambda (marker) (file-exists-p (concat dir "/" marker)))
                      deft-hints--markers)
        (setq found (funcall find (deft-hints--source-dirs dir))))
      (let ((parent (directory-file-name (file-name-directory dir))))
        (setq dir (and (not (file-exists-p (concat dir "/.git")))
                       (not (equal parent dir))
                       parent))))
    found))

(defun deft-hints--load-ns (info ns)
  "The analysis of the file that defines NS, looked for from INFO, or nil."
  (if (equal ns (deft-hints--i-ns info))
      info
    (when-let ((file (deft-hints--i-file info)))
      (let* ((key (concat file "\n" ns))
             (found (gethash key deft-hints--ns-files 'unknown)))
        (when (eq found 'unknown)
          (setq found (puthash key (deft-hints--find-ns-file info ns) deft-hints--ns-files)))
        (and found (deft-hints--load found))))))

;;; Resolution

(defun deft-hints--find-def (defs name pos)
  "The definition of NAME among DEFS, the types or protos of one file.
Names can be defined again, as in a test file: at offset POS it is the
last definition before POS, or the first one when none comes before.
From another file (POS nil) it is the last one."
  (let (found)
    (catch 'done
      (dolist (def defs)
        (when (equal (plist-get def :name) name)
          (when (and pos (> (plist-get def :start) pos))
            (throw 'done (or found def)))
          (setq found def)))
      found)))

(defun deft-hints--defs (info kind)
  "The definitions of KIND, types or protos, in INFO."
  (if (eq kind 'types) (deft-hints--i-types info) (deft-hints--i-protos info)))

(defun deft-hints--resolve (info text kind pos)
  "What the symbol TEXT, written in the file of INFO at POS, names.
KIND is types, protos, or ctors: a constructor >Name names the type
Name.  Returns (DEF . INFO) with INFO the file of the definition, or
nil."
  (pcase-let* ((`(,qualifier . ,name) (deft-hints--split text))
               (referred name))
    (when (eq kind 'ctors)
      (setq kind (and (> (length name) 1) (eq (aref name 0) ?>) 'types)
            name (substring name (min 1 (length name)))))
    (cl-flet ((in-ns (ns at)
                (when-let* ((other (deft-hints--load-ns info ns))
                            (def (deft-hints--find-def (deft-hints--defs other kind) name
                                                       (and (eq other info) at))))
                  (cons def other))))
      (cond
       ((null kind) nil)
       (qualifier
        (in-ns (or (cdr (assoc qualifier (deft-hints--i-aliases info))) qualifier) pos))
       ((when-let ((def (deft-hints--find-def (deft-hints--defs info kind) name pos)))
          (cons def info)))
       ((assoc referred (deft-hints--i-refers info))
        (in-ns (cdr (assoc referred (deft-hints--i-refers info))) nil))
       (t (seq-some (lambda (ns) (in-ns ns nil)) (deft-hints--i-refer-all info)))))))

(defun deft-hints--resolve-var (info text)
  "The var the symbol TEXT names in INFO, as \"NAMESPACE/NAME\".
It is not looked up."
  (pcase-let ((`(,qualifier . ,name) (deft-hints--split text)))
    (concat (if qualifier
                (or (cdr (assoc qualifier (deft-hints--i-aliases info))) qualifier)
              (or (cdr (assoc name (deft-hints--i-refers info))) (deft-hints--i-ns info)))
            "/" name)))

(defun deft-hints--field-keyword (name owner from)
  "The keyword field NAME of a type in OWNER as it must be written in FROM.
As in the deft when that is the same file, else with ::alias/ resolved."
  (if (or (eq owner from) (not (string-prefix-p "::" name)))
      name
    (pcase-let* ((`(,qualifier . ,short) (deft-hints--split (substring name 2)))
                 (ns (if qualifier
                         (cdr (assoc qualifier (deft-hints--i-aliases owner)))
                       (deft-hints--i-ns owner))))
      (if ns (concat ":" ns "/" short) name))))

(defun deft-hints--required-methods (def info seen)
  "The multimethods a type must implement for protocol DEF of file INFO.
Its own, its :external-methods, then those of the protocols it
:extends.  SEEN is a hash table of the protocols already visited.
Returns a list of (\"NAMESPACE/NAME\" NAMESPACE NAME ARGS)."
  (let ((key (concat (deft-hints--i-ns info) "/" (plist-get def :name))))
    (unless (gethash key seen)
      (puthash key t seen)
      (let ((ns (deft-hints--i-ns info)))
        (append
         (mapcar (lambda (m) (list (concat ns "/" (car m)) ns (car m) (cdr m)))
                 (plist-get def :methods))
         (mapcar (lambda (external)
                   (let* ((var (deft-hints--resolve-var info external))
                          (parts (deft-hints--split-var var)))
                     (list var (car parts) (cdr parts) "[this]")))
                 (plist-get def :externals))
         (seq-mapcat (lambda (parent)
                       (when-let ((found (deft-hints--resolve info parent 'protos
                                                              (plist-get def :start))))
                         (deft-hints--required-methods (car found) (cdr found) seen)))
                     (plist-get def :extends)))))))

(defun deft-hints--split-var (var)
  "Split VAR, \"NAMESPACE/NAME\", at its first slash into (NAMESPACE . NAME)."
  (let ((i (string-search "/" var)))
    (cons (substring var 0 i) (substring var (1+ i)))))

(defun deft-hints--missing-methods (info deft-node block)
  "The lines to show under protocol BLOCK of the deft form DEFT-NODE in INFO.
One per method of the protocol that the block neither implements nor
:allows-external."
  (let* ((proto (plist-get block :proto))
         (allowed (cdr (assoc ":allows-external" (plist-get block :opts))))
         (found (and (deft-hints--sym-p proto)
                     (not (deft-hints--kw-p allowed ":all"))
                     (deft-hints--resolve info (deft-hints--n-text proto) 'protos
                                          (deft-hints--n-start deft-node))))
         done lines)
    (when found
      (dolist (impl (plist-get block :impls))
        (let ((head (car (deft-hints--n-kids impl))))
          (when (deft-hints--sym-p head)
            ;; An unqualified method name is in the namespace of the protocol.
            (push (if (car (deft-hints--split (deft-hints--n-text head)))
                      (deft-hints--resolve-var info (deft-hints--n-text head))
                    (concat (deft-hints--i-ns (cdr found)) "/" (deft-hints--n-text head)))
                  done))))
      (when (deft-hints--is allowed 'vec)
        (dolist (m (deft-hints--n-kids allowed))
          (when (deft-hints--sym-p m)
            (push (deft-hints--resolve-var info (deft-hints--n-text m)) done))))
      (pcase-dolist (`(,key ,ns ,name ,args)
                     (deft-hints--required-methods (car found) (cdr found)
                                                   (make-hash-table :test #'equal)))
        (unless (member key done)
          (push key done)
          (push (format "(%s %s ..)"
                        (if (equal ns (deft-hints--i-ns (cdr found)))
                            name
                          (concat (or (car (rassoc ns (deft-hints--i-aliases info))) ns) "/" name))
                        args)
                lines))))
    (nreverse lines)))

;;; Annotation

(defconst deft-hints--let-like
  '("let" "let*" "loop" "loop*" "when-let" "when-some" "when-first" "with-open"
    "with-local-vars" "dotimes" "doseq" "for" "go-loop")
  "Forms whose second element is a binding vector for the rest of the form.")

(defconst deft-hints--if-let '("if-let" "if-some")
  "Forms whose binding vector is for the next form only.")

(defconst deft-hints--fn-like '("fn" "fn*" "defn" "defn-" "defmacro")
  "Forms with a parameter vector, or several bodies that start with one.")

(defvar deft-hints--info nil "The file being annotated.")
(defvar deft-hints--fields nil "Field uses found so far, as (START . END), newest first.")
(defvar deft-hints--hints nil "Hints found so far, as (KIND LINE COL TEXT), newest first.")

(defun deft-hints--bound-names (target)
  "The local names the binding TARGET introduces.
TARGET is a symbol, or a vector or map destructuring."
  (pcase (and target (deft-hints--n-type target))
    ('sym (and (not (equal (deft-hints--n-text target) "&"))
               (list (deft-hints--n-text target))))
    ('vec (seq-mapcat #'deft-hints--bound-names (deft-hints--n-kids target)))
    ('map
     (let ((kids (deft-hints--n-kids target))
           names)
       (while kids
         (let ((key (car kids))
               (value (cadr kids)))
           (cond
            ((not (deft-hints--kw-p key))
             (setq names (append names (deft-hints--bound-names key))))
            ((equal (deft-hints--n-text key) ":as")
             (setq names (append names (deft-hints--bound-names value))))
            ((and (string-match-p "\\`::?\\(.*/\\)?\\(keys\\|strs\\|syms\\)\\'"
                                  (deft-hints--n-text key))
                  (deft-hints--is value 'vec))
             ;; {:keys [a :b c/d]} binds a, b and d
             (dolist (kid (deft-hints--n-kids value))
               (when (memq (deft-hints--n-type kid) '(sym kw))
                 (setq names (append names
                                     (list (replace-regexp-in-string
                                            "\\`\\(::?\\)?\\(.*/\\)?" ""
                                            (deft-hints--n-text kid))))))))))
         (setq kids (cddr kids)))
       names))))

(defun deft-hints--symbol-fields (def)
  "The names of the fields of type DEF that deft binds as symbols."
  (mapcar #'car (seq-remove #'cadr (plist-get def :fields))))

(defun deft-hints--hint (kind offset col text)
  "Record the hint TEXT of KIND under the line of OFFSET, indented by COL."
  (push (list kind (deft-hints--line deft-hints--info offset) col text) deft-hints--hints))

(defun deft-hints--walk-all (nodes active)
  "Walk each of NODES with the fields ACTIVE."
  (dolist (node nodes) (deft-hints--walk node active)))

(defun deft-hints--walk-bindings (vec active)
  "Walk the values of the binding vector VEC of a let, for and the like.
Values see the targets before them.  Returns the fields of ACTIVE that
are still active after the last binding."
  (let ((kids (deft-hints--n-kids vec)))
    (while kids
      (let ((target (car kids))
            (value (cadr kids)))
        (cond
         ((not (deft-hints--kw-p target))
          (when value (deft-hints--walk value active))
          (setq active (seq-difference active (deft-hints--bound-names target))))
         ;; :let, :when and :while of for and doseq
         ((and (equal (deft-hints--n-text target) ":let") (deft-hints--is value 'vec))
          (setq active (deft-hints--walk-bindings value active)))
         (value (deft-hints--walk value active))))
      (setq kids (cddr kids)))
    active))

(defun deft-hints--walk (node active)
  "Record the field uses and the hints in NODE.
ACTIVE is the list of field names bound at this point and not shadowed."
  (let ((info deft-hints--info)
        (kids (deft-hints--n-kids node))
        (head (deft-hints--head node)))
    (cond
     ((deft-hints--sym-p node)
      (when (and (not (deft-hints--n-quoted node)) (member (deft-hints--n-text node) active))
        (push (cons (deft-hints--n-start node) (deft-hints--n-end node)) deft-hints--fields)))

     ((null kids))

     ((equal head "defnt")
      ;; (defnt name docstring? attr-map? [params] Type conds? body...)
      (let* ((rest (nthcdr 2 kids))
             (rest (if (deft-hints--is (car rest) 'str) (cdr rest) rest))
             (rest (if (deft-hints--is (car rest) 'map) (cdr rest) rest))
             (type (cadr rest))
             (found (and (deft-hints--is (car rest) 'vec)
                         (deft-hints--sym-p type)
                         (deft-hints--resolve info (deft-hints--n-text type) 'types
                                              (deft-hints--n-start node)))))
        (if (not found)
            (deft-hints--walk-all (cdr kids) active)
          (deft-hints--hint
           'fields (1- (deft-hints--n-end type))
           (+ 2 (deft-hints--col info (deft-hints--n-start node)))
           (format "[%s]"
                   (mapconcat (lambda (field)
                                (if (cadr field)
                                    (deft-hints--field-keyword (car field) (cdr found) info)
                                  (car field)))
                              (plist-get (car found) :fields) " ")))
          ;; a map is pre/post conditions only when a body follows it
          (deft-hints--walk-all
           (nthcdr (if (and (deft-hints--is (nth 2 rest) 'map) (nthcdr 3 rest)) 3 2) rest)
           (seq-union active (deft-hints--symbol-fields (car found)))))))

     ((equal head "witht")
      ;; (witht [Type value :skip-fields [a b]] body...)
      (let* ((spec (and (deft-hints--is (nth 1 kids) 'vec) (deft-hints--n-kids (nth 1 kids))))
             (found (and (deft-hints--sym-p (car spec))
                         (deft-hints--resolve info (deft-hints--n-text (car spec)) 'types
                                              (deft-hints--n-start node))))
             (opts (cddr spec))
             skip)
        (when (cadr spec) (deft-hints--walk (cadr spec) active))
        (while opts
          (if (deft-hints--kw-p (car opts) ":skip-fields")
              (setq skip (and (deft-hints--is (cadr opts) 'vec) (cadr opts))
                    opts nil)
            (setq opts (cddr opts))))
        (deft-hints--walk-all
         (cddr kids)
         (if found
             (seq-union active
                        (seq-difference (deft-hints--symbol-fields (car found))
                                        (and skip (mapcar #'deft-hints--n-text
                                                          (deft-hints--n-kids skip)))))
           active))))

     ((equal head "deft")
      (let ((def (deft-hints--parse-deft node)))
        (if (not def)
            (deft-hints--walk-all (cdr kids) active)
          (let ((inside (seq-union active (deft-hints--symbol-fields def))))
            (dolist (block (plist-get def :blocks))
              ;; (method [this args] body...) binds the fields like witht
              (dolist (impl (plist-get block :impls))
                (deft-hints--walk-all (cddr (deft-hints--n-kids impl)) inside))
              (let ((col (deft-hints--col info (deft-hints--n-start (plist-get block :proto)))))
                (dolist (line (deft-hints--missing-methods info node block))
                  (deft-hints--hint 'missing (1- (deft-hints--n-end (plist-get block :last)))
                                    col line))))))))

     ((equal head "defp"))

     ;; Forms that bind locals, which may shadow a field.
     ((and active head
           (or (member head deft-hints--let-like) (member head deft-hints--if-let))
           (deft-hints--is (nth 1 kids) 'vec))
      (let ((inner (deft-hints--walk-bindings (nth 1 kids) active)))
        (if (member head deft-hints--let-like)
            (deft-hints--walk-all (cddr kids) inner)
          (when (nth 2 kids) (deft-hints--walk (nth 2 kids) inner))
          (deft-hints--walk-all (nthcdr 3 kids) active))))

     ((and active (member head deft-hints--fn-like))
      (let ((rest (cdr kids))
            (inner active))
        (when (deft-hints--sym-p (car rest))
          (setq inner (remove (deft-hints--n-text (car rest)) inner)
                rest (cdr rest)))
        (while (or (deft-hints--is (car rest) 'str) (deft-hints--is (car rest) 'map))
          (setq rest (cdr rest)))
        (if (deft-hints--is (car rest) 'vec)
            (deft-hints--walk-all
             (cdr rest) (seq-difference inner (deft-hints--bound-names (car rest))))
          (dolist (kid rest)
            (if (and (deft-hints--is kid 'list)
                     (deft-hints--is (car (deft-hints--n-kids kid)) 'vec))
                (deft-hints--walk-all
                 (cdr (deft-hints--n-kids kid))
                 (seq-difference inner (deft-hints--bound-names (car (deft-hints--n-kids kid)))))
              (deft-hints--walk kid inner))))))

     ((and active (equal head "letfn") (deft-hints--is (nth 1 kids) 'vec))
      (let* ((fns (seq-filter (lambda (f) (deft-hints--is f 'list))
                              (deft-hints--n-kids (nth 1 kids))))
             (inner (seq-difference
                     active
                     (mapcar (lambda (f) (deft-hints--n-text (car (deft-hints--n-kids f))))
                             (seq-filter (lambda (f) (deft-hints--sym-p (car (deft-hints--n-kids f))))
                                         fns)))))
        (dolist (f fns)
          (deft-hints--walk-all
           (cddr (deft-hints--n-kids f))
           (seq-difference inner (deft-hints--bound-names (nth 1 (deft-hints--n-kids f))))))
        (deft-hints--walk-all (cddr kids) inner)))

     ((and active (member head '("as->" "catch")))
      (when (nth 1 kids) (deft-hints--walk (nth 1 kids) active))
      (deft-hints--walk-all
       (nthcdr 3 kids) (seq-difference active (deft-hints--bound-names (nth 2 kids)))))

     (t (deft-hints--walk-all kids active)))))

(defun deft-hints--annotate (info)
  "What to draw for the file of INFO, whatever point does.
Returns (FIELDS . HINTS).  FIELDS is a list of (START . END), the uses
of a field that deft binds there.  HINTS is a list of (KIND LINE COL
TEXT): lines to show under the 0-based LINE, indented by COL; KIND is
`fields' or `missing'."
  (let ((deft-hints--info info)
        (deft-hints--fields nil)
        (deft-hints--hints nil))
    (deft-hints--walk-all (deft-hints--i-root info) nil)
    (cons (nreverse deft-hints--fields) (nreverse deft-hints--hints))))

(defun deft-hints--ctor-hint (info offset)
  "The hint for the constructor call around OFFSET in INFO.
That is the innermost (>Type ...) or (alias/>Type ...) that OFFSET is
inside of and whose type is known.  Returns (ctor LINE COL TEXT) or
nil."
  (let (found)
    (cl-labels ((visit (node)
                  (when (and (deft-hints--n-kids node)
                             (< (deft-hints--n-start node) offset)
                             (<= offset (if (deft-hints--n-closed node)
                                            (1- (deft-hints--n-end node))
                                          (deft-hints--n-stop node))))
                    (let ((head (car (deft-hints--n-kids node))))
                      (when-let* (((deft-hints--is node 'list))
                                  ((deft-hints--sym-p head))
                                  (type (deft-hints--resolve info (deft-hints--n-text head) 'ctors
                                                             (deft-hints--n-start node))))
                        (setq found (cons head type))))
                    (mapc #'visit (deft-hints--n-kids node)))))
      (mapc #'visit (deft-hints--i-root info)))
    (pcase found
      (`(,head ,def . ,owner)
       (list 'ctor
             (deft-hints--line info (deft-hints--n-start head))
             (deft-hints--col info (deft-hints--n-start head))
             (if (plist-get def :fields)
                 (mapconcat (pcase-lambda (`(,name ,keyword ,optional))
                              (concat (if keyword
                                          (deft-hints--field-keyword name owner info)
                                        (concat ":" name))
                                      (and optional " (optional)")))
                            (plist-get def :fields) " ")
               "(no arguments)"))))))

;;; Display

(defvar-local deft-hints--state nil
  "The last analysis of the buffer: (TICK GENERATION INFO FIELDS HINTS).")

(defvar-local deft-hints--drawn nil
  "A list of the list of hints that is drawn, to tell when to draw again.
Or `error' after an error, which is reported once.")

(defvar-local deft-hints--timer nil
  "The idle timer that will update the display of the buffer.")

(defconst deft-hints--kinds
  '((fields deft-show-fields deft-hints-fields-hint)
    (missing deft-show-missing-methods deft-hints-missing-method)
    (ctor deft-show-constructor-args deft-hints-constructor-hint))
  "For each kind of hint, the option that turns it on and its face.")

(defun deft-hints--delete-overlays (property)
  "Delete the overlays of the buffer that have PROPERTY."
  (save-restriction
    (widen)
    (dolist (overlay (overlays-in (point-min) (point-max)))
      (when (overlay-get overlay property)
        (delete-overlay overlay)))))

(defun deft-hints--draw-fields (fields)
  "Highlight FIELDS, a list of (START . END) offsets."
  (deft-hints--delete-overlays 'deft-hints-field)
  (when deft-highlight-fields
    (pcase-dolist (`(,start . ,end) fields)
      (let ((overlay (make-overlay (1+ start) (1+ end))))
        (overlay-put overlay 'deft-hints-field t)
        (overlay-put overlay 'evaporate t)
        (overlay-put overlay 'face 'deft-hints-field)))))

(defun deft-hints--draw-hints (hints)
  "Show HINTS, a list of (KIND LINE COL TEXT), as lines under their LINE."
  (deft-hints--delete-overlays 'deft-hints-hint)
  (let (lines)
    ;; LINE to its lines of text, in the order of HINTS
    (pcase-dolist (`(,kind ,line ,col ,text) hints)
      (push (concat (make-string col ?\s) (propertize text 'face (nth 2 (assq kind deft-hints--kinds))))
            (alist-get line lines)))
    (save-excursion
      (save-restriction
        (widen)
        (pcase-dolist (`(,line . ,texts) lines)
          (goto-char (point-min))
          (forward-line line)
          (let* ((eol (line-end-position))
                 (text (mapconcat #'identity (nreverse texts) "\n"))
                 (overlay
                  (if (< eol (point-max))
                      ;; On the newline, so that the lines come after it
                      ;; and point at the end of the line stays there.
                      (let ((overlay (make-overlay eol (1+ eol) nil t)))
                        (overlay-put overlay 'after-string (concat text "\n"))
                        (overlay-put overlay 'evaporate t)
                        overlay)
                    ;; The last line has no newline: start with one.  The
                    ;; space before it is where the cursor is drawn when
                    ;; point is here; without it that is after the lines.
                    (let ((overlay (make-overlay eol eol nil t t)))
                      (overlay-put overlay 'after-string
                                   (concat (propertize " " 'cursor t) "\n" text))
                      overlay))))
            (overlay-put overlay 'deft-hints-hint t)))))))

(defun deft-hints--update (&optional force)
  "Bring the display of the buffer up to date; with FORCE, draw it all again."
  (when deft-hints-mode
    (condition-case err
        ;; Each level of nesting in the text is a few levels of Lisp.
        (let ((tick (buffer-chars-modified-tick))
              (max-lisp-eval-depth (max max-lisp-eval-depth 10000)))
          (when force (setq deft-hints--state nil))
          (unless (and (eq tick (nth 0 deft-hints--state))
                       (eq deft-hints--generation (nth 1 deft-hints--state)))
            (let* ((info (deft-hints--analyze
                          (save-restriction
                            (widen)
                            (buffer-substring-no-properties (point-min) (point-max)))
                          (and buffer-file-name (expand-file-name buffer-file-name))))
                   (annotations (deft-hints--annotate info)))
              (setq deft-hints--state
                    (list tick deft-hints--generation info (car annotations) (cdr annotations))
                    deft-hints--drawn nil)
              (deft-hints--draw-fields (car annotations))))
          (let* ((ctor (and (nth 2 deft-hints--state)
                            (not (use-region-p))
                            (deft-hints--ctor-hint (nth 2 deft-hints--state) (1- (point)))))
                 (hints (seq-filter (lambda (hint)
                                      (symbol-value (nth 1 (assq (car hint) deft-hints--kinds))))
                                    (append (nth 4 deft-hints--state) (and ctor (list ctor))))))
            (unless (equal (list hints) deft-hints--drawn)
              (deft-hints--draw-hints hints)
              (setq deft-hints--drawn (list hints)))))
      ;; Such as a form that is nested too deep.  Nothing is drawn until
      ;; the text changes; it is said once, not at every change.
      (error
       (deft-hints--delete-overlays 'deft-hints-field)
       (deft-hints--delete-overlays 'deft-hints-hint)
       (unless (and deft-hints--state (null (nth 2 deft-hints--state)))
         (message "deft-hints: %s" (error-message-string err)))
       (setq deft-hints--state (list (buffer-chars-modified-tick) deft-hints--generation nil nil nil)
             deft-hints--drawn nil)))))

(defun deft-hints--schedule (&rest _)
  "Update the display of the current buffer once Emacs is idle."
  (when (timerp deft-hints--timer) (cancel-timer deft-hints--timer))
  (setq deft-hints--timer
        (run-with-idle-timer deft-hints-idle-delay nil
                             (lambda (buffer)
                               (when (buffer-live-p buffer)
                                 (with-current-buffer buffer
                                   (deft-hints--update))))
                             (current-buffer))))

(defun deft-hints-refresh ()
  "Look at the other files of the project again and redraw.
Files are checked when the buffer changes or a `deft-hints-mode' buffer
is saved; use this after a file changed in some other way."
  (interactive)
  (clrhash deft-hints--ns-files)
  (clrhash deft-hints--dirs)
  (setq deft-hints--generation (1+ deft-hints--generation))
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (bound-and-true-p deft-hints-mode) (get-buffer-window buffer t))
        (deft-hints--update t)))))

;;;###autoload
(define-minor-mode deft-hints-mode
  "Highlight the fields deft binds and show hints for deft forms.
See `deft-highlight-fields', `deft-show-fields',
`deft-show-constructor-args' and
`deft-show-missing-methods'."
  :lighter nil
  (dolist (hook '(post-command-hook after-change-functions window-configuration-change-hook))
    (if deft-hints-mode
        (add-hook hook #'deft-hints--schedule nil t)
      (remove-hook hook #'deft-hints--schedule t)))
  (if deft-hints-mode
      (progn
        (add-hook 'after-save-hook #'deft-hints-refresh nil t)
        (deft-hints--update t))
    (remove-hook 'after-save-hook #'deft-hints-refresh t)
    (when (timerp deft-hints--timer) (cancel-timer deft-hints--timer))
    (setq deft-hints--timer nil deft-hints--state nil deft-hints--drawn nil)
    (deft-hints--delete-overlays 'deft-hints-field)
    (deft-hints--delete-overlays 'deft-hints-hint)))

(provide 'deft-hints)
;;; deft-hints.el ends here
