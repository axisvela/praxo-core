(import '[com.axisvela.praxo PraxoException]
        '[com.axisvela.praxo.agent Agent AgentOptions Session ToolScope]
        '[com.axisvela.praxo.model Message Model Request Response ToolCall]
        '[com.axisvela.praxo.policy Action Decision Hook]
        '[com.axisvela.praxo.tool FuncTool Registry]
        '[java.util LinkedHashMap List])

(def effects (atom 0))

(def model
  (reify Model
    (generate [_ request]
      (if (some #(= "tool" (.role %)) (.messages request))
        (Response/of (Message/of "assistant" "hello from Clojure"))
        (let [arguments (doto (LinkedHashMap.) (.put "text" "allowed"))]
          (Response/of (Message/assistant "" (List/of (ToolCall. "echo-1" "echo" arguments)))))))))

(defn policy [allow]
  (reify Hook
    (authorize [_ action]
      (cond
        (= "model.generate" (.kind action)) (Decision/allow "sample model")
        (and (= "tool.invoke" (.kind action)) (= "echo" (.toolName action)))
        (if allow (Decision/allow "sample echo") (Decision/deny "sample deny"))
        :else (Decision/deny "unsupported action")))))

(defn options [allow]
  (let [registry (Registry.)
        options (AgentOptions. model)]
    (.register registry (FuncTool. "echo" "Echo arguments"
                      (reify java.util.function.Function
                        (apply [_ arguments]
                          (swap! effects inc)
                          arguments))))
    (set! (.tools options) registry)
    (set! (.policy options) (policy allow))
    (set! (.scope options) (ToolScope/named (into-array String ["echo"])))
    (set! (.maxSteps options) 4)
    (set! (.requirePolicy options) true)
    (set! (.requireToolScope options) true)
    options))

(def allowed (.run (Agent. (options true)) (Session. "allowed") "hello"))
(when-not (= "hello from Clojure" (.output allowed))
  (throw (ex-info "unexpected output" {:output (.output allowed)})))
(when-not (= 1 @effects)
  (throw (ex-info "unexpected allowed effects" {:effects @effects})))

(def denied (atom false))
(try
  (.run (Agent. (options false)) (Session. "denied") "hello")
  (catch PraxoException error
    (reset! denied (= "AGENT_POLICY_DENIED" (.code error)))))
(when-not (and @denied (= 1 @effects))
  (throw (ex-info "deny path did not preserve zero effects" {:effects @effects})))

(println "Clojure sample passed:" (.output allowed))
