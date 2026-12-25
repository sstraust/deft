(ns shapes.core-test
  (:require [clojure.test :refer :all]
            [deft.core :refer :all]
            [shapes.core :refer :all]
            [shapes.geo :as g]))

(deftest redefinition
  (testing "the first definition"
    (deft Box [width])
    (defnt box-size [b] Box
      [width depth]))
  (testing "the second definition"
    (deft Box [width depth])
    (defnt box-size [b] Box
      (* width depth))
    (is (= 6 (box-size (>Box :width 2 :depth 3))))))

(deftest from-other-namespaces
  (defnt r2 [c] Circle
    (* radius radius))
  (defnt n [p] g/Point
    (+ x y))
  (deft Token []
    Named)
  (deft Marker [::g/pos - g/Point]
    g/Movable
    (move [this dx dy] this))
  (is (some? (>Circle :radius 2.0 ::g/pos (g/>Point :x 1.0 :y 1.0)))))
