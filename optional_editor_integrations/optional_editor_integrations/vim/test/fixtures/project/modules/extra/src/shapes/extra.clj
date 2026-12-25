(ns shapes.extra
  "In a second source directory of the project."
  (:require [deft.core :refer [defnt]]
            [shapes.geo :as geo]
            [shapes.support :as support]))

;; the file of this source directory, not the one of src/
(defnt probe [p] support/Probe
  in-extra)

;; a file of the other source directory
(defnt norm2 [p] geo/Point
  (+ (* x x) (* y y)))
