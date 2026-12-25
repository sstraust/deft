(ns shapes.core
  (:require [clojure.string :as str]
            [deft.core :refer [deft defp defnt witht]]
            [shapes.draw :as draw]
            [shapes.geo :as geo :refer [Point >Point]]))

;; --- protocols

(defp Shape
  (area [this])
  (perimeter [this])
  (scale [this factor] [this fx
                        fy] "Two arities: the first one is shown."))

(defp Drawable
  :external-methods [draw/draw {:method draw/erase :key-fn identity}])

(defp Named
  (label [this]))

(defp Sprite :extends [Shape Drawable geo/Movable]
  (frame [this n]))

;; --- types

(deft Circle [radius - :double
              ::geo/pos - Point
              :optional colour - :keyword
              :optional border])

;; every method is implemented: nothing to show
(deft Square [side - :double]
  Shape
  (area [this] (* side side))
  (perimeter [this] (* 4 side))
  (scale [this factor] (>Square :side (* side factor)))
  Named
  (label [this] (str "square " side)))

;; two methods of Shape are missing, and the one of Named
(deft Rect [width height]
  Shape
  (area [this] (* width height))
  Named)

;; a method from another namespace is implemented under its alias
(deft Blob [mass]
  Drawable
  (draw/draw [this] (println "blob" mass)))

(defmethod draw/erase ::Dot [this] nil)
(deft Dot []
  Drawable :allows-external [draw/erase]
  (draw/draw [this] nil))

(defmethod draw/draw ::Ghost [this] nil)
(defmethod draw/erase ::Ghost [this] nil)
(deft Ghost []
  Drawable :allows-external :all)

;; Sprite extends three protocols, one of which extends another
(deft Hero [::geo/pos - Point lives] :record-like
  Sprite
  (frame [this n] (mod n lives))
  (area [this] 1.0)
  (geo/move [this dx dy] this))

;; --- defnt

(defnt circle-area [c] Circle
  (* Math/PI radius radius))

(defnt describe
  "The docstring and the attr-map come before the params."
  {:added "1.0"}
  [c prefix] Circle
  {:pre [(string? prefix) radius]}
  (str prefix " r=" radius (when colour (str " " (name colour)))))

(defnt shadows [c radius] Circle
  ;; the field wins over the parameter of the same name
  (let [r radius                       ; the field
        radius (* 2 r)                 ; a local from here on
        {:keys [colour] :as m} c]      ; shadowed by destructuring
    (println radius colour border m)   ; only border is the field
    (fn [border] (+ border r))         ; shadowed by the parameter
    (for [x (range radius)
          :let [border x]
          :when (pos? border)]
      [x border]))
  [radius colour border])              ; the fields again

(defnt more-shadows [c] Circle
  (if-let [radius (:r c)]
    radius                             ; the local
    radius)                            ; the field: else does not see the binding
  (loop [border 0] (when (< border 3) (recur (inc border))))
  (letfn [(colour [radius] (* 2 radius border))]
    (colour radius))
  (as-> radius border (inc border))
  (try (/ 1 radius) (catch Exception colour (str colour border)))
  (doseq [[radius colour] [[1 2]]] (prn radius colour border))
  (when-let [{:keys [radius]} c] radius)
  #(+ % radius)
  (map (fn ([radius] radius) ([a b] (+ a b radius))) [1])
  'radius `radius #'radius :radius ::radius "radius" c/radius radius' ; radius
  #_(ignored radius)
  (str radius))

(defn witht-demo [c p]
  (witht [Circle c]
    (witht [Point p :skip-fields [y]]
      [radius x y])))

(defnt unknown-type [c] Hexagon
  (* 6 radius))

(defn plain [radius] (* 2 radius))

;; --- constructors

(def unit (>Circle :radius 1.0 ::geo/pos (>Point :x 0.0 :y 0.0)))
(def origin (geo/>Point :x 0.0
                        :y 0.0))
(def sq (>Square :side 2.0))
(def ghost (>Ghost))
(def other [(> 1 0) (>= 1 0) (>Hexagon :a 1)])
