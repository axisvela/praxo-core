package kelivela

import com.axisvela.kelivela.Client
import com.axisvela.praxo.tool.Tool
import java.util.UUID

class KelivelaTools(client: Client, sandboxId: String) {
  def tools(): java.util.List[Tool] = {
    val items = new java.util.ArrayList[Tool]()
    items.add(tool("fs.read", "Read a UTF-8 file from the remote sandbox.") { args =>
      val path = args.get("path").asInstanceOf[String]
      val result = client.readFile(sandboxId, path)
      java.util.Map.of("path", path, "content", new String(result.data()))
    })
    items.add(tool("fs.write", "Write a UTF-8 file in the remote sandbox.") { args =>
      val entry = client.writeFile(sandboxId, args.get("path").asInstanceOf[String],
        args.get("content").asInstanceOf[String].getBytes(), "")
      java.util.Map.of("path", entry.path(), "size", entry.size())
    })
    items.add(tool("fs.list", "List files in a remote sandbox directory.") { args =>
      val path = Option(args.get("path")).map(_.asInstanceOf[String]).getOrElse("")
      java.util.Map.of("entries", client.listEntries(sandboxId, path))
    })
    items.add(tool("fs.delete", "Delete a file or directory in the remote sandbox.") { args =>
      val path = args.get("path").asInstanceOf[String]
      val recursive = Option(args.get("recursive")).exists(_.asInstanceOf[Boolean])
      client.deleteFile(sandboxId, path, recursive)
      java.util.Map.of("path", path, "status", "deleted")
    })
    items.add(tool("fs.execute", "Execute a command in the remote sandbox.") { args =>
      val command = args.get("command").asInstanceOf[java.util.List[String]]
      val operation = client.submitOperation(sandboxId, UUID.randomUUID().toString(),
        new Client.SubmitOperationRequest("command", command))
      val result = client.waitOperation(operation.id(), java.time.Duration.ofSeconds(35))
      java.util.Map.of("exitCode", result.exitCode(), "stdout", result.stdout(), "stderr", result.stderr())
    })
    items
  }

  private def tool(name: String, description: String)(
      invoke: java.util.Map[String, Any] => Any): Tool =
    new Tool {
      override def name(): String = name
      override def description(): String = description
      override def invoke(arguments: java.util.Map[String, Any]): Any = invoke(arguments)
    }
}
