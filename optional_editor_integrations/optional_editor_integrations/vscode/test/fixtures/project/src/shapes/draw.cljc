(ns shapes.draw)

(defmulti draw (fn [shape & _] (:type shape)))
(defmulti erase :type)
