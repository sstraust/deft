(ns shapes.geo
  (:require [deft.core :refer [deft defp defnt witht]]))

(deft Point [x - :double
             y - :double])

;; anything positioned has a ::pos key
(defp Positioned
  :required-keys [::pos - Point])

(defp Movable
  "Things that can move."
  :extends [Positioned]
  (move [this dx dy])
  (reset [this]))

(defnt norm [p] Point
  (Math/sqrt (+ (* x x) (* y y))))
