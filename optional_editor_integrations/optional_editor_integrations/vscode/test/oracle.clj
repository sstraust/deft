;; What the real deft library makes of the fixtures.
;;
;;   cd test/fixtures/project && clojure -M:test ../../oracle.clj
;;
;; prints one line per deft and defp form of the fixture files that are
;; complete Clojure, in the order they appear:
;;
;;   type NS/Name FIELD...       FIELD is a symbol or the keyword of the
;;                               map key, followed by ? when optional
;;   bound NS/Name SYMBOL...     what witht binds for the type
;;   deft NS/Name ok|throws      whether the deft form evaluates (it
;;                               throws when a protocol is not implemented)
;;   proto NS/Name METHOD...     the multimethods the protocol requires
;;
;; test/facts.js prints the same from the static analysis; the two
;; outputs must be equal (see test/oracle.sh).
(require '[deft.core :as deft]
         '[clojure.java.io :as io]
         '[clojure.string :as str])

(def files ["src/shapes/draw.cljc" "src/shapes/geo.clj" "src/shapes/core.clj"
            "test/shapes/core_test.clj" "src/shapes/edge_cases.clj"])

(defn var-name
  "The qualified name of the var that holds multimethod mf."
  [mf]
  (some (fn [n]
          (some (fn [[sym v]]
                  (when (and (bound? v) (identical? @v mf))
                    (str (ns-name n) "/" sym)))
                (ns-interns n)))
        (all-ns)))

(defn head? [form names]
  (and (seq? form) (symbol? (first form)) (contains? names (name (first form)))))

(defn report-deft [[_ type-name fields :as form]]
  (let [qualified (str (ns-name *ns*) "/" type-name)
        result (try (eval form) "ok" (catch Throwable _ "throws"))]
    (println "type" qualified
             (str/join " " (for [[field _ flags] (deft/compute-fields-to-types fields)]
                             (str field (when (contains? flags :optional) "?")))))
    (println "bound" qualified
             (str/join " " (filter symbol? (get @deft/deft-fields-map (symbol qualified)))))
    (println "deft" qualified result)))

(defn report-defp [[_ proto-name :as form]]
  (eval form)
  (println "proto" (str (ns-name *ns*) "/" proto-name)
           (str/join " " (map (comp var-name :deft.core/multimethod)
                              (:deft.core/implements-methods @(resolve proto-name))))))

(defn visit
  "Evaluate and report the deft and defp forms inside form, at any depth."
  [form]
  (cond
    (head? form #{"deft"}) (report-deft form)
    (head? form #{"defp"}) (report-defp form)
    (coll? form) (run! visit form)))

(doseq [file files]
  (binding [*ns* *ns*]
    (with-open [reader (java.io.PushbackReader. (io/reader file))]
      (loop []
        (let [form (read {:eof ::eof :read-cond :allow} reader)]
          (when-not (= form ::eof)
            (cond
              (head? form #{"ns" "defmulti" "defmethod"}) (eval form)
              :else (visit form))
            (recur)))))))
