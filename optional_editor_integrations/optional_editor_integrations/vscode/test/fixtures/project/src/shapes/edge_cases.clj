(ns shapes.edge-cases
  "Cases that the other files do not reach."
  (:require [deft.core :refer [deft defp defnt witht]]
            [shapes.core :as core :refer [Circle]]
            [shapes.draw :as draw]
            [shapes.geo]
            [shapes.geo :as-alias g]
            [shapes.screen-kinds :as screens :refer [>Screen]]
            [shapes.support :as support]))

;; a type that is defined further down the file
(defnt early [x] Late
  (inc late-field))

(deft Late [late-field])

;; a map that is the only body is the body, not conditions
(defnt as-map [l] Late
  {:value late-field})

;; the value of a witht is outside of it
(defnt nested [l] Late
  (witht [Circle (assoc core/unit :radius late-field)]
    (* radius late-field)))

;; a method that is required twice is listed once
(defp Erasable
  :external-methods [draw/erase])

(defp Canvas
  :extends [core/Drawable Erasable]
  (clear [this]))

(deft Board []
  Canvas)

;; a parameter of a method is not a use of the field of that name; in the
;; body the field shadows the parameter
(defp Resizable
  (resize [this size]))

(deft Sized [size]
  Resizable
  (resize [this size] (* 2 size)))

;; the name of a fn shadows inside the fn
(defnt countdown [s] Sized
  ((fn size [n] (if (pos? n) (size (dec n)) n)) size))

;; the value of a binding does not see the binding
(defnt doubled [s] Sized
  (let [size (* 2 size)]
    size))

;; :as binds
(defnt whole [s] Sized
  (+ size (let [{:keys [a] :as size} {:a 1}]
            (count size))))

;; a namespace as qualifier, without an alias
(defnt far [p] shapes.geo/Point
  (+ x y))

;; a keyword field whose namespace is an :as-alias
(deft Pin [::g/pos label])

;; the constructor is referred, the type is not; the namespace has a dash
(defnt pixels [s] screens/Screen
  (* width height dpi))

(def screen (>Screen :width 1920 :height 1080 :dpi 96))

;; the file of this source directory, not the one of modules/extra
(defnt probe [p] support/Probe
  in-src)
