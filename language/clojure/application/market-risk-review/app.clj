(ns market-risk-review
  (:require [clojure.spec.alpha :as spec]
            [clojure.string :as string])
  (:import '[com.axisvela.praxo.agent Agent AgentOptions Session]
           '[com.axisvela.praxo.model Message Model Response ToolCall]
           '[com.axisvela.praxo.policy Decision Hook]
           '[com.axisvela.praxo.tool FuncTool Registry]
           '[java.util LinkedHashMap]))

(spec/def ::account #{"account-100"})
(spec/def ::shares pos-int?)
(spec/def ::price pos?)

(defn valid-portfolio? [portfolio]
  (and (spec/valid? ::account (:account portfolio))
       (spec/valid? ::shares (:shares portfolio))
       (spec/valid? ::price (:price portfolio))))

(defn entry [key value]
  (doto (LinkedHashMap.) (.put key value)))

(defn portfolio-fixture []
  {:account "account-100"
   :shares 100
   :price 50
   :risk-limit 5000
   :proposed-shares 200})

(defn review-tools [state]
  (let [read-tool (FuncTool. "read_portfolio"
                      "Read a fixed portfolio and compute proposed exposure."
                      (reify java.util.function.Function
                        (apply [_ arguments]
                          (swap! state update :reads inc)
                          (when (:fail? @state)
                            (throw (ex-info "synthetic market data unavailable"
                                    {:code "PORTFOLIO_UNAVAILABLE"})))
                          (when-not (= "account-100" (.get arguments "account"))
                            (throw (ex-info "account outside scope"
                                    {:code "AGENT_POLICY_DENIED"})))
                          (let [portfolio (portfolio-fixture)]
                            (when-not (valid-portfolio? portfolio)
                              (throw (ex-info "invalid portfolio fixture"
                                      {:code "INVALID_FIXTURE"})))
                            (assoc portfolio :exposure 10000 :within-limit false))))
        draft-tool (FuncTool. "draft_rebalance"
                      "Draft a review-only rebalance; never executes a trade."
                      (reify java.util.function.Function
                        (apply [_ arguments]
                          (swap! state update :drafts inc)
                          (when-not (= "review_rebalance" (.get arguments "action"))
                            (throw (ex-info "unsupported draft action"
                                    {:code "AGENT_POLICY_DENIED"})))
                          {:rebalance-id "rebalance-100"
                           :account "account-100"
                           :action "review_rebalance"
                           :status "draft_only"
                           :review_required true
                           :trades_executed 0})))]
    [read-tool draft-tool]))

(defn fixture-model [account]
  (reify Model
    (generate [_ request]
      (let [tool-messages (filter #(= "tool" (.role %)) (.messages request))
            count (count tool-messages)]
        (cond
          (zero? count)
          (Response/of (Message/assistant "" [(ToolCall. "portfolio-1"
                                               "read_portfolio"
                                               (entry "account" account))]))

          (= count 1)
          (Response/of (Message/assistant "" [(ToolCall. "rebalance-1"
                                               "draft_rebalance"
                                               (doto (LinkedHashMap.)
                                                 (.put "account" account)
                                                 (.put "action" "review_rebalance")))])) 

          :else
          (Response/of (Message/of "assistant"
                          "{\"status\":\"draft_only\",\"trades_executed\":0}")))))))

(defn review-policy []
  (reify Hook
    (authorize [_ action]
      (cond
        (= "model.generate" (.kind action)) (Decision/allow "fixture model")
        (not= "tool.invoke" (.kind action)) (Decision/deny "unsupported action")
        (not= "account-100" (.get (.arguments action) "account"))
        (Decision/deny "only account-100 is in scope")
        (= "read_portfolio" (.toolName action)) (Decision/allow "fixed portfolio read")
        (= "draft_rebalance" (.toolName action))
        (Decision/allow "review-only rebalance draft")
        :else (Decision/deny "unknown tool")))))

(defn error-code [error]
  (try
    (.code error)
    (catch Throwable _
      (get (ex-data error) :code))))

(defn run-review [account fail?]
  (let [state (atom {:reads 0 :drafts 0 :fail? fail?})
        registry (Registry.)
        [read-tool draft-tool] (review-tools state)
        options (AgentOptions. (fixture-model account))]
    (.register registry read-tool)
    (.register registry draft-tool)
    (set! (.tools options) registry)
    (set! (.policy options) (review-policy))
    (set! (.allowedTools options) ["read_portfolio" "draft_rebalance"])
    (set! (.maxSteps options) 5)
    (set! (.requirePolicy options) true)
    (set! (.requireToolScope options) true)
    (try
      (let [result (.run (Agent. options) (Session. "clojure-market-risk")
                   "Review the fixed portfolio and draft a review-only rebalance.")]
        {:output (.output result) :reads (:reads @state) :drafts (:drafts @state) :error nil})
      (catch Exception error
        {:output nil :reads (:reads @state) :drafts (:drafts @state)
         :error (error-code error)}))))

(defn -main [& _args]
  (let [state (run-review "account-100" false)]
    (when (or (:error state)
              (not= 1 (:reads state))
              (not= 1 (:drafts state))
              (not (string/includes? (:output state) "\"trades_executed\":0")))
      (throw (ex-info "success verification failed" state))))
  (let [denied (run-review "account-200" false)]
    (when (or (not= "AGENT_POLICY_DENIED" (:error denied))
              (not (zero? (:reads denied)))
              (not (zero? (:drafts denied))))
      (throw (ex-info "denial verification failed" denied))))
  (println "Clojure market-risk reference application: review-only checks passed"))

(-main)

