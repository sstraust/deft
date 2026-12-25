(ns shapes.screen
  (:require [shapes.core :refer [Circle]]
            [shapes.edge-cases :as edge]
            [shapes.screen-kinds :as screens])
  (:require-macros [deft.core :refer [deft defnt]]))

;; shapes/screen_kinds.cljs, not .clj
(defnt pixels [s] screens/Screen
  (* width height pixel-ratio))

;; a keyword field of another file, whose alias is not known here
(defnt pin-label [p] edge/Pin
  (str label))

;; a definition in this file comes before a referred one
(deft Circle [diameter])

(defnt across [c] Circle
  diameter)
