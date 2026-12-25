(ns shapes.spec-examples
  (:require [deft.core :refer [deft defp defnt]]))

;; The examples of the instructions, at the moment they are typed.

(deft MyType [symbol1 symbol2 :optional symbol3]
  )

(defnt foo [x y] MyType
  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))

(defp MyProtocol
  (required-method1 [arg1 arg2])
  (required-method2 [some-other-arg]))

(deft MyImpl [field1 field2]
  MyProtocol
  )

(deft MyOtherImpl [field1 field2]
  MyProtocol
  (required-method2 [this] field2))

(>MyType 
