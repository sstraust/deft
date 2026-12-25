(ns shapes.app
  (:require [shapes.geo :as geo]
            [shapes.core :as core :refer [Circle]])
  (:require-macros [deft.core :refer [deft defnt witht defp]]))

(deft Layer [shapes visible?]
  core/Named)

(defnt top [layer] Layer
  (when visible? (first shapes)))

(defnt ring [c] Circle
  (* 2 radius))

(def layer (>Layer :shapes [(core/>Circle :radius 1.0)] :visible? true))
