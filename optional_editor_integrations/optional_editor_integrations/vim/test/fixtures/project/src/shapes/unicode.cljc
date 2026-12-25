(ns shapes.unicode
  (:require [deft.core :refer [deft defnt]]))

(deft Größe [breite höhe λ])

#?(:clj  (defnt fläche [g] Größe (* breite höhe))    ; "λ" breite
   :cljs (defnt fläche [g] Größe (* breite höhe λ)))

(defnt beschreibung [g] Größe
  (str "→ breite 😀" breite \λ λ "höhe" höhe 😀 breite))

(def größe (>Größe :breite 1 :höhe 2 :λ 3))
