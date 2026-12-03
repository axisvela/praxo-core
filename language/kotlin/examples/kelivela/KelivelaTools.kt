package kelivela

import com.axisvela.kelivela.Client
import com.axisvela.praxo.tool.Tool

class KelivelaTools(
    private val client: Client,
    private val sandboxId: String,
) {
    fun tools(): List<Tool> = listOf(
        tool("fs.read", "Read a UTF-8 file from the remote sandbox.") { args ->
            val path = args["path"] as String
            val data = client.readFile(sandboxId, path).data
            mapOf("path" to path, "content" to String(data))
        },
        tool("fs.write", "Write a UTF-8 file in the remote sandbox.") { args ->
            val value = client.writeFile(
                sandboxId,
                args["path"] as String,
                (args["content"] as String).toByteArray(),
                "",
            )
            mapOf("path" to value.path(), "size" to value.size(), "version" to (value.version() ?: ""))
        },
        tool("fs.list", "List files in a remote sandbox directory.") { args ->
            val path = args["path"] as String? ?: ""
            mapOf("entries" to client.listEntries(sandboxId, path).map {
                mapOf("path" to it.path(), "name" to it.name(), "size" to it.size(), "isDir" to it.isDir())
            })
        },
        tool("fs.delete", "Delete a file or directory in the remote sandbox.") { args ->
            val path = args["path"] as String
            client.deleteFile(sandboxId, path, args["recursive"] as Boolean? ?: false)
            mapOf("path" to path, "status" to "deleted")
        },
        tool("fs.execute", "Execute a command in the remote sandbox.") { args ->
            @Suppress("UNCHECKED_CAST")
            val argv = (args["command"] as List<String>)
            val operation = client.submitOperation(
                sandboxId,
                java.util.UUID.randomUUID().toString(),
                Client.SubmitOperationRequest("command", argv),
            )
            val result = client.waitOperation(operation.id(), java.time.Duration.ofSeconds(35))
            mapOf(
                "exitCode" to (result.exitCode() ?: 0),
                "stdout" to (result.stdout() ?: ""),
                "stderr" to (result.stderr() ?: ""),
            )
        },
    )

    private fun tool(name: String, description: String, invoke: (Map<String, Any>) -> Any): Tool =
        object : Tool {
            override fun name(): String = name
            override fun description(): String = description
            override fun invoke(arguments: Map<String, Any>): Any = invoke(arguments)
        }
}
