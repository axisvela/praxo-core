(ns kelivela.tools
  (:import [com.axisvela.kelivela Client Client$SubmitOperationRequest]
           [com.axisvela.praxo.tool Tool]
           [java.util UUID]))

(defn- tool [name description invoke]
  (reify Tool
    (name [_] name)
    (description [_] description)
    (invoke [_ arguments] (invoke arguments))))

(defn tools [^Client client sandbox-id]
  [(tool "fs.read" "Read a UTF-8 file from the remote sandbox."
         (fn [arguments]
           (let [path (get arguments "path")
                 result (.readFile client sandbox-id path)]
             {"path" path "content" (String. (.data result))})))
   (tool "fs.write" "Write a UTF-8 file in the remote sandbox."
         (fn [arguments]
           (let [entry (.writeFile client sandbox-id (get arguments "path")
                                   (.getBytes (get arguments "content")) "")]
             {"path" (.path entry) "size" (.size entry)})))
   (tool "fs.list" "List files in a remote sandbox directory."
         (fn [arguments]
           {"entries" (vec (.listEntries client sandbox-id (or (get arguments "path") "")))}))
   (tool "fs.delete" "Delete a file or directory in the remote sandbox."
         (fn [arguments]
           (let [path (get arguments "path")]
             (.deleteFile client sandbox-id path (boolean (get arguments "recursive")))
             {"path" path "status" "deleted"})))
   (tool "fs.execute" "Execute a command in the remote sandbox."
         (fn [arguments]
           (let [operation (.submitOperation client sandbox-id (str (UUID/randomUUID))
                             (com.axisvela.kelivela.Client$SubmitOperationRequest.
                               "command" (vec (get arguments "command"))))
                 result (.waitOperation client (.id operation) (java.time.Duration/ofSeconds 35))]
             {"exitCode" (or (.exitCode result) 0)
              "stdout" (or (.stdout result) "")
              "stderr" (or (.stderr result) "")})))])
