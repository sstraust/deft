(ns shapes.typing
  (:require [deft.core :refer [deft defp defnt]]
            [shapes.core :as core]
            [shapes.geo :as geo]))

;; Every form below is unfinished, as it is while being typed.

(defp Stack
  (push [this item])
  (pop-item [this])
  (size [this]))

(deft Pile [items
            :optional limit - :int]
  Stack
  (push [this item] (update this ::items conj item limit)

(defnt peek-item [pile] Pile
  (last items

(def p (>Pile :items [1 2]

(defnt half [c] core/Circ

(defnt area [c] core/Circle

(deft Heap [items] Stack (size [this] (count items)) core/Named

(deft Queue [items - [:vector :any] :optional
